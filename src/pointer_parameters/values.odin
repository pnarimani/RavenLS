package pointer_parameters

import "../sema"
import "../syntax"
import "../usages"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
Uses :: struct {
	groups:        [dynamic]sema.Target,
	is_used_as_value: bool,
}

@(private)
is_used_as_value :: proc(search: ^usages.Search, file: ^syntax.File, offset: int) -> bool {
	subject, is_found := usages.subject_at(search, file, offset)
	if !is_found {
		return true
	}
	uses := Uses{groups = make([dynamic]sema.Target)}
	unresolved := len(search.unresolved)
	for next := 0; ; next += 1 {
		if !usages.visit(search, &subject, &uses, note) {
			return true
		}
		usages.visit_excluded(search, &subject, &uses, note)
		usages.visit_collections_outside(search, &subject, &uses, note)
		is_incomplete := !search.is_complete && subject.reach != .File
		if uses.is_used_as_value || is_incomplete || len(search.unresolved) > unresolved {
			return true
		}
		if next >= len(uses.groups) {
			return false
		}
		group := uses.groups[next]
		holder := usages.file_at(search, group.path)
		if holder == nil {
			return true
		}
		subject, is_found = usages.subject_at(search, holder, group.offset, .Name)
		if !is_found {
			return true
		}
	}
}

@(private = "file")
note :: proc(usage: ^usages.Usage, uses: ^Uses) {
	#partial switch usage.role {
	case .Declaration, .Call, .Import, .Package_Clause, .Argument_Name, .Field_Name:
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
		uses.is_used_as_value = true
	case:
		uses.is_used_as_value = true
	}
}
