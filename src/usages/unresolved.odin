package usages

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:os"

@(private = "file")
Place :: enum u8 {
	Bare,
	Key,
	Selected,
	Implicit,
}

@(private)
might_be :: proc(session: ^sema.Session, file: ^syntax.File, subject: ^Subject, occurrence: ^sema.Occurrence) -> bool {
	if is_name_of_setting(occurrence.path) || is_argument_of_builtin(session, file, occurrence.path) {
		return false
	}
	place, base := place_of(occurrence.path)
	is_member := subject.kind == .Field || .Enum_Value in subject.flags
	switch {
	case is_member:
		return place != .Bare
	case subject.kind == .Parameter:
		return place == .Key || place == .Bare && is_near(subject, file, occurrence)
	case subject.kind == .Label:
		return false
	case subject.reach == .File && subject.standing.relation == .Local:
		return place == .Bare && is_near(subject, file, occurrence)
	case subject.kind == .Import:
		return place == .Bare
	case place == .Bare:
		return os.dir(file.path) == subject.directory
	case place == .Selected:
		_, is_name := base.derived.(^ast.Ident)
		if !is_name {
			return false
		}
		qualifier, _ := sema.occurrence_at(session, file, base.pos.offset, context.temp_allocator)
		return qualifier.symbol == nil
	}
	return false
}

@(private = "file")
is_near :: proc(subject: ^Subject, file: ^syntax.File, occurrence: ^sema.Occurrence) -> bool {
	if file.path != subject.path || len(occurrence.path) == 0 {
		return false
	}
	start, end := syntax.extent_of(occurrence.path[0])
	for target in subject.declarations {
		if start <= target.offset && target.offset <= end {
			return true
		}
	}
	return false
}

@(private = "file")
place_of :: proc(path: []^ast.Node) -> (place: Place, base: ^ast.Expr) {
	if len(path) < 2 {
		return
	}
	node := path[len(path) - 1]
	#partial switch parent in path[len(path) - 2].derived {
	case ^ast.Selector_Expr:
		if parent.field == node {
			return .Selected, parent.expr
		}
	case ^ast.Implicit_Selector_Expr:
		return .Implicit, nil
	case ^ast.Field_Value:
		if parent.field == node {
			return .Key, nil
		}
	}
	return
}

@(private = "file")
is_name_of_setting :: proc(path: []^ast.Node) -> bool {
	if len(path) < 2 {
		return false
	}
	call, is_call := path[len(path) - 2].derived.(^ast.Call_Expr)
	if !is_call || len(call.args) == 0 || call.args[0] != path[len(path) - 1] {
		return false
	}
	directive, is_directive := call.expr.derived.(^ast.Basic_Directive)
	return is_directive && directive.name == "config"
}

@(private = "file")
is_argument_of_builtin :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node) -> bool {
	if len(path) < 3 {
		return false
	}
	pair, is_pair := path[len(path) - 2].derived.(^ast.Field_Value)
	call, is_call := path[len(path) - 3].derived.(^ast.Call_Expr)
	if !is_pair || !is_call || pair.field != path[len(path) - 1] {
		return false
	}
	_, end := syntax.extent_of(call.expr)
	callee, is_known := sema.occurrence_at(session, file, end, context.temp_allocator)
	return is_known && callee.symbol != nil && callee.symbol.kind == .Builtin
}
