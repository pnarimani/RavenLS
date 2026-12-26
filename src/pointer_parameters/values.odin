package pointer_parameters

import "../sema"
import "../syntax"
import "../usages"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
Uses :: struct {
	own:     sema.Target,
	subject: ^usages.Subject,
	groups:  [dynamic]sema.Target,
	needed:  [dynamic]int,
	is_fixed: bool,
}

@(private)
Given :: struct {
	needed:   []int,
	is_fixed: bool,
}

@(private)
given_from_outside :: proc(search: ^usages.Search, file: ^syntax.File, offset: int) -> Given {
	subject, is_found := usages.subject_at(search, file, offset)
	if !is_found {
		return {is_fixed = true}
	}
	uses := Uses{own = {file.path, offset}, subject = &subject, groups = make([dynamic]sema.Target), needed = make([dynamic]int)}
	unresolved := len(search.unresolved)
	for next := 0; ; next += 1 {
		if !usages.visit(search, &subject, &uses, note) {
			return {is_fixed = true}
		}
		usages.visit_excluded(search, &subject, &uses, note)
		usages.visit_collections_outside(search, &subject, &uses, note)
		is_incomplete := !search.is_complete && subject.reach != .File
		if uses.is_fixed || is_incomplete || len(search.unresolved) > unresolved {
			return {is_fixed = true}
		}
		if next >= len(uses.groups) {
			return {needed = uses.needed[:]}
		}
		uses.subject = nil
		group := uses.groups[next]
		holder := usages.file_at(search, group.path)
		if holder == nil {
			return {is_fixed = true}
		}
		subject, is_found = usages.subject_at(search, holder, group.offset, .Name)
		if !is_found {
			return {is_fixed = true}
		}
	}
}

@(private = "file")
note :: proc(usage: ^usages.Usage, uses: ^Uses) {
	#partial switch usage.role {
	case .Declaration:
		is_variant := uses.subject != nil && (usage.file.path != uses.own.path || usage.start != uses.own.offset)
		if is_variant && usages.is_subject(usage.session, usage.written, uses.subject) {
			compare_variant(usage, uses)
		}
	case .Call, .Import, .Package_Clause, .Argument_Name, .Field_Name:
	case .Group_Member:
		#reverse for node in usage.path {
			declaration := node.derived.(^ast.Value_Decl) or_continue
			if len(declaration.names) == 1 {
				group := sema.Target{strings.clone(usage.file.path), declaration.names[0].pos.offset}
				if !slice.contains(uses.groups[:], group) {
					append(&uses.groups, group)
				}
				return
			}
		}
		uses.is_fixed = true
	case:
		uses.is_fixed = true
	}
}

@(private = "file")
compare_variant :: proc(usage: ^usages.Usage, uses: ^Uses) {
	literal, declaration, is_found := variant_at(usage.path)
	if !is_found || !keeps_its_own_signature(declaration, literal) {
		uses.is_fixed = true
		return
	}
	index := 0
	for field in literal.type.params.list {
		for expression in field.names {
			name, is_named := expression.derived.(^ast.Ident)
			is_only_read: bool
			if is_named && field.type != nil {
				_, is_only_read = read_only_uses(usage.session, usage.file, literal, name)
			}
			if !is_only_read && !slice.contains(uses.needed[:], index) {
				append(&uses.needed, index)
			}
			index += 1
		}
	}
}

@(private = "file")
variant_at :: proc(path: []^ast.Node) -> (literal: ^ast.Proc_Lit, declaration: ^ast.Value_Decl, ok: bool) {
	if len(path) < 2 {
		return
	}
	declaration = path[len(path) - 2].derived.(^ast.Value_Decl) or_return
	for name, i in declaration.names {
		if name == path[len(path) - 1] && i < len(declaration.values) {
			literal = ast.unparen_expr(declaration.values[i]).derived.(^ast.Proc_Lit) or_return
			return literal, declaration, true
		}
	}
	return
}
