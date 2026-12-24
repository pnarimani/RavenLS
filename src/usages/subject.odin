package usages

import "../index"
import "../sema"
import "../syntax"
import "../workspace"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

Reach :: enum u8 {
	File,
	Package,
	Workspace,
}

Meaning :: enum u8 {
	Declaration,
	Name,
}

Subject :: struct {
	name:         string,
	kind:         sema.Symbol_Kind,
	flags:        sema.Symbol_Flags,
	path:         string,
	directory:    string,
	reach:        Reach,
	declarations: []sema.Target,
	standing:     sema.Standing,
	other_names:  []string,
	home:         Maybe([2]int),
	is_package:      bool,
	is_in_workspace: bool,
}

subject_at :: proc(search: ^Search, file: ^syntax.File, offset: int, meaning := Meaning.Declaration) -> (subject: Subject, ok: bool) {
	if start, end, has_clause := package_clause(file); has_clause && start <= offset && offset <= end {
		return package_subject(search, file), true
	}
	session := session_for(search, file)
	occurrence := sema.occurrence_at(session, file, offset, context.temp_allocator) or_return
	return subject_of(search, session, occurrence.symbol if meaning == .Declaration else occurrence.written)
}

subject_of :: proc(search: ^Search, session: ^sema.Session, symbol: ^sema.Symbol) -> (subject: Subject, ok: bool) {
	target := sema.target_of(session, symbol) or_return
	directory := os.dir(target.path)
	standing := sema.standing_of(session, symbol)
	other_names := make([dynamic]string)
	if method := sema.method_name_of(symbol); method != "" && method != symbol.name {
		append(&other_names, strings.clone(method))
	}
	is_in_workspace := !workspace.is_library(search.view.settings, directory)
	if !is_in_workspace && symbol.kind == .Procedure {
		append(&other_names, ..sema.groups_with(session, symbol))
	}
	subject = {
		name            = strings.clone(symbol.name),
		kind            = symbol.kind,
		flags           = symbol.flags,
		path            = target.path,
		directory       = strings.clone(directory),
		reach           = reach_of(symbol, standing),
		declarations    = declarations_of(search, session, target, standing),
		standing        = clone_standing(standing),
		other_names     = other_names[:],
		home            = home_of(search, symbol, target, standing),
		is_in_workspace = is_in_workspace,
	}
	if subject.reach == .Package && standing.relation == .Itself && subject.kind != .Library && is_public_for_some_target(search, subject.name, directory) {
		subject.reach = .Workspace
	}
	return subject, true
}

@(private = "file")
home_of :: proc(search: ^Search, symbol: ^sema.Symbol, target: sema.Target, standing: sema.Standing) -> Maybe([2]int) {
	is_nested := standing.relation == .Local || standing.relation == .Parameter
	#partial switch symbol.kind {
	case .Import, .Library, .Field:
		is_nested = false
	}
	file := file_at(search, target.path)
	if !is_nested || file == nil || .Enum_Value in symbol.flags {
		return nil
	}
	for declaration in syntax.tree(file).decls {
		start, end := syntax.extent_of(declaration)
		if start <= target.offset && target.offset <= end {
			return [2]int{start, end}
		}
	}
	return nil
}

@(private)
places_to_check :: proc(subject: ^Subject, file: ^syntax.File, word: string) -> []int {
	places := sema.places_of(file, word)
	home, has_home := subject.home.?
	if !has_home || word != subject.name {
		return places
	}
	is_variant := subject.standing.relation == .Parameter && file.path != subject.path && os.dir(file.path) == subject.directory
	if is_variant && index.has_word(file.text, subject.standing.declaration) {
		return places
	}
	kept := 0
	for place in places {
		is_at_home := file.path == subject.path && home[0] <= place && place <= home[1]
		if is_at_home || can_name_an_argument(file.text, place, place + len(word)) {
			places[kept] = place
			kept += 1
		}
	}
	return places[:kept]
}

@(private = "file")
can_name_an_argument :: proc(text: string, start, end: int) -> bool {
	before := strings.trim_right_space(text[:start])
	if strings.has_suffix(before, ".") {
		return true
	}
	after := strings.trim_left_space(text[end:])
	is_followed_by_value := strings.has_prefix(after, "=") && !strings.has_prefix(after, "==")
	return is_followed_by_value || strings.has_prefix(after, "/*") || strings.has_prefix(after, "//")
}

@(private = "file")
clone_standing :: proc(standing: sema.Standing) -> (cloned: sema.Standing) {
	cloned = standing
	cloned.directory = strings.clone(standing.directory)
	cloned.path = strings.clone(standing.path)
	cloned.declaration = strings.clone(standing.declaration)
	cloned.member = strings.clone(standing.member)
	return
}

@(private = "file")
declarations_of :: proc(search: ^Search, session: ^sema.Session, target: sema.Target, standing: sema.Standing) -> []sema.Target {
	declarations := make([dynamic]sema.Target)
	append(&declarations, target)
	file := file_at(search, target.path)
	if standing.relation != .Local || file == nil {
		return declarations[:]
	}
	occurrence, is_found := sema.occurrence_at(session, file, target.offset, context.temp_allocator)
	if !is_found {
		return declarations[:]
	}
	name := file.text[occurrence.start:occurrence.end]
	path := occurrence.path
	at := len(path) - 1
	for at > 0 && !is_value_declaration(path[at]) {
		at -= 1
	}
	outermost: ^ast.When_Stmt
	for at -= 1; at > 0; at -= 1 {
		if _, is_block := path[at].derived.(^ast.Block_Stmt); is_block {
			continue
		}
		outermost = path[at].derived.(^ast.When_Stmt) or_break
	}
	if outermost == nil {
		return declarations[:]
	}
	alternatives := make([dynamic]sema.Target)
	append(&alternatives, target)
	collect_alternatives(&alternatives, target.path, name, outermost)
	if len(alternatives) > 1 && is_used_after(session, file, name, outermost, alternatives[:]) {
		return alternatives[:]
	}
	return declarations[:]
}

@(private = "file")
is_used_after :: proc(session: ^sema.Session, file: ^syntax.File, name: string, statement: ^ast.When_Stmt, declarations: []sema.Target) -> bool {
	_, end := syntax.extent_of(statement)
	for occurrence in sema.occurrences_of(session, file, name, context.temp_allocator) {
		if occurrence.start < end {
			continue
		}
		if occurrence.symbol == nil {
			return true
		}
		for target in declarations {
			if sema.is_target(session, occurrence.symbol, target) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
is_value_declaration :: proc(node: ^ast.Node) -> bool {
	_, is_value := node.derived.(^ast.Value_Decl)
	return is_value
}

@(private = "file")
collect_alternatives :: proc(declarations: ^[dynamic]sema.Target, path, name: string, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.When_Stmt:
		collect_alternatives(declarations, path, name, node.body)
		collect_alternatives(declarations, path, name, node.else_stmt)
	case ^ast.Block_Stmt:
		for inner in node.stmts {
			if _, is_block := inner.derived.(^ast.Block_Stmt); !is_block {
				collect_alternatives(declarations, path, name, inner)
			}
		}
	case ^ast.Value_Decl:
		for declared in node.names {
			ident := declared.derived.(^ast.Ident) or_continue
			target := sema.Target{path, ident.pos.offset}
			if ident.name == name && !slice.contains(declarations[:], target) {
				append(declarations, target)
			}
		}
	}
}

is_subject :: proc(session: ^sema.Session, symbol: ^sema.Symbol, subject: ^Subject) -> bool {
	if symbol == nil || symbol.name != subject.name {
		return false
	}
	for target in subject.declarations {
		if sema.is_target(session, symbol, target) {
			return true
		}
	}
	return subject.standing.relation != .Local && symbol.kind != .Import && sema.is_same_declaration(sema.standing_of(session, symbol), subject.standing)
}

@(private = "file")
reach_of :: proc(symbol: ^sema.Symbol, standing: sema.Standing) -> Reach {
	#partial switch symbol.kind {
	case .Import, .Label:
		return .File
	case .Library:
		return .Package
	case .Field:
		return .Workspace
	case .Parameter:
		return .File if .Result in symbol.flags else .Workspace
	}
	if .Enum_Value in symbol.flags {
		return .Workspace
	}
	switch standing.relation {
	case .Local:
		return .File if symbol.package_ != nil else .Workspace
	case .Member, .Parameter:
		return .Workspace
	case .Itself:
		switch standing.visibility {
		case .File:
			return .File
		case .Package:
			return .Package
		case .Public:
		}
	}
	return .Workspace
}
