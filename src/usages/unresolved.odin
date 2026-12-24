package usages

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

@(private = "file")
Place :: enum u8 {
	Bare,
	Key,
	Selected,
	Implicit,
}

@(private = "file")
Answer :: enum u8 {
	No,
	Yes,
	If_Qualifier_Is_Unknown,
	Unless_Argument_Of_Builtin,
}

Unresolved :: struct {
	using target: sema.Target,
	reason:       string,
}

@(private)
Doubts :: struct {
	starts:  [dynamic]int,
	reasons: [dynamic]string,
	answers: [dynamic]Answer,
	depends: [dynamic]int,
}

@(private)
note_unknown :: proc(doubts: ^Doubts, file: ^syntax.File, subject: ^Subject, occurrence: ^sema.Occurrence) {
	answer, depends := could_be(file, subject, occurrence)
	if answer == .Yes {
		if callee, is_argument := callee_of_argument(occurrence.path); is_argument {
			depends = callee.pos.offset
			answer = .Unless_Argument_Of_Builtin
		}
	}
	if answer == .No {
		return
	}
	if doubts.starts == nil {
		doubts^ = {make([dynamic]int, context.temp_allocator), make([dynamic]string, context.temp_allocator), make([dynamic]Answer, context.temp_allocator), make([dynamic]int, context.temp_allocator)}
	}
	append(&doubts.starts, occurrence.start)
	append(&doubts.reasons, reason_for_doubt(occurrence.path))
	append(&doubts.answers, answer)
	append(&doubts.depends, depends)
}

@(private)
settle_doubts :: proc(search: ^Search, session: ^sema.Session, file: ^syntax.File, doubts: ^Doubts) {
	if len(doubts.starts) == 0 {
		return
	}
	places := make([dynamic]int, 0, len(doubts.starts), context.temp_allocator)
	for answer, i in doubts.answers {
		if answer != .Yes {
			append(&places, doubts.depends[i])
		}
	}
	slice.sort(places[:])
	known := make(map[int]^sema.Symbol, context.temp_allocator)
	for found in sema.occurrences_at(session, file, slice.unique(places[:]), context.temp_allocator) {
		known[found.start] = found.symbol
	}
	for start, i in doubts.starts {
		symbol := known[doubts.depends[i]]
		is_doubtful := true
		#partial switch doubts.answers[i] {
		case .If_Qualifier_Is_Unknown:
			is_doubtful = symbol == nil
		case .Unless_Argument_Of_Builtin:
			is_doubtful = symbol == nil || symbol.kind != .Builtin
		}
		if is_doubtful {
			append(&search.unresolved, Unresolved{{strings.clone(file.path), start}, doubts.reasons[i]})
		}
	}
}

@(private = "file")
could_be :: proc(file: ^syntax.File, subject: ^Subject, occurrence: ^sema.Occurrence) -> (answer: Answer, depends: int) {
	if is_name_of_setting(occurrence.path) {
		return .No, 0
	}
	place, base := place_of(occurrence.path)
	is_member := subject.kind == .Field || .Enum_Value in subject.flags
	is_possible: bool
	switch {
	case is_member:
		is_possible = place != .Bare
	case subject.kind == .Parameter:
		is_possible = place == .Key || place == .Bare && is_near(subject, file, occurrence)
	case subject.kind == .Label:
	case subject.reach == .File && subject.standing.relation == .Local:
		is_possible = place == .Bare && is_near(subject, file, occurrence)
	case subject.kind == .Import:
		is_possible = place == .Bare
	case place == .Bare:
		is_possible = os.dir(file.path) == subject.directory
	case place == .Selected:
		if qualifier, is_name := base.derived.(^ast.Ident); is_name {
			return .If_Qualifier_Is_Unknown, qualifier.pos.offset
		}
	}
	return .Yes if is_possible else .No, 0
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
callee_of_argument :: proc(path: []^ast.Node) -> (callee: ^ast.Ident, ok: bool) {
	if len(path) < 3 {
		return
	}
	pair := path[len(path) - 2].derived.(^ast.Field_Value) or_return
	call := path[len(path) - 3].derived.(^ast.Call_Expr) or_return
	if pair.field != path[len(path) - 1] {
		return
	}
	#partial switch called in call.expr.derived {
	case ^ast.Ident:
		return called, true
	case ^ast.Selector_Expr:
		return called.field, called.field != nil
	}
	return
}

reason_for_doubt :: proc(path: []^ast.Node) -> string {
	if is_conditional(path) {
		return "it is in a branch that is not compiled here"
	}
	for node in path {
		if literal, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure && literal.type != nil && literal.type.generic {
			return "its type depends on a type parameter"
		}
	}
	return "its type is unknown"
}
