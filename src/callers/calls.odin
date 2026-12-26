package callers

import "../refactor"
import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:slice"
import "core:strings"

Noted_Call :: struct {
	path:        string,
	open:        int,
	outcome:     sema.Outcome,
	suitability: sema.Suitability,
	target:      sema.Target,
}

read_call :: proc(r: ^Callers, work: ^File_Work, found: Found_Call, is_copied := false) -> (is_ours: bool, ok: bool) {
	call := sema.call_at(work.session, work.file, found.call.open.offset + 1)
	if len(call.candidates) == 0 || call.group != nil && call.outcome != .Selected {
		refuse_declaration(r, work, found.call.open.offset, "it is unknown which procedure a call calls")
		return
	}
	if is_copied && call.group != nil {
		refuse_declaration(r, work, found.call.open.offset, "a removed argument that has to stay calls a procedure group")
		return
	}
	noted := Noted_Call {
		path        = strings.clone(work.file.path),
		open        = found.call.open.offset,
		outcome     = call.outcome,
		suitability = call.candidates[0].suitability,
	}
	noted.target, _ = sema.target_of(work.session, call.candidates[0].symbol)
	if !is_copied {
		append(&r.noted, noted)
	}
	for variant in r.variants {
		is_ours ||= variant.path == noted.target.path && variant.offset == noted.target.offset
	}
	for carrier in r.carriers {
		is_ours ||= carrier.is_ours && carrier.place == noted.target
	}
	return is_ours, true
}

watch_calls :: proc(r: ^Callers) {
	for noted in r.noted {
		if !slice.contains(r.also[:], noted.path) {
			append(&r.also, noted.path)
		}
	}
	for group in r.groups {
		if !slice.contains(r.also[:], group.path) {
			append(&r.also, group.path)
		}
	}
	r.inspection = {r, inspect}
}

@(private = "file")
inspect :: proc(data: rawptr, plan: ^refactor.Plan, checked: refactor.Checked_File) {
	r := (^Callers)(data)
	for noted in r.noted {
		if noted.path != checked.path {
			continue
		}
		call := sema.call_at(checked.new_session, checked.new_file, refactor.new_offset(plan, noted.path, noted.open) + 1)
		target: sema.Target
		suitability: sema.Suitability
		if len(call.candidates) > 0 {
			suitability = call.candidates[0].suitability
			target, _ = sema.target_of(checked.new_session, call.candidates[0].symbol)
		}
		is_same := call.outcome == noted.outcome && suitability == noted.suitability
		if noted.outcome == .Selected {
			is_same &&= target == refactor.moved_target(plan, noted.target)
		}
		if !is_same {
			refactor.refusef(plan, "a call would not mean the same, in %s", refactor.place_of(plan.search, checked.old_file, noted.open))
			return
		}
	}
	check_constants(r, plan, checked)
	for group in r.groups {
		if group.path == checked.path {
			check_group(plan, checked, group)
		}
	}
}

@(private = "file")
check_constants :: proc(r: ^Callers, plan: ^refactor.Plan, checked: refactor.Checked_File) {
	Search :: struct {
		opens: map[int]int,
		plan:  ^refactor.Plan,
		file:  refactor.Checked_File,
	}
	search := Search{make(map[int]int), plan, checked}
	for noted in r.noted {
		if noted.path == checked.path {
			search.opens[refactor.new_offset(plan, noted.path, noted.open)] = noted.open
		}
	}
	if len(search.opens) == 0 {
		return
	}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil || search.plan.reason != "" {
				return nil
			}
			call, is_call := node.derived.(^ast.Call_Expr)
			if !is_call {
				return visitor
			}
			written := search.opens[call.open.offset] or_else -1
			if written < 0 {
				return visitor
			}
			for argument in call.args {
				if problem := refactor.compile_problem(search.file.new_session, search.file.new_file, argument); problem != "" {
					refactor.refusef(search.plan, "the code would not compile, because %s in %s", problem, refactor.place_of(search.plan.search, search.file.old_file, written))
					break
				}
			}
			return visitor
		},
	}
	offsets := make([dynamic]int, context.temp_allocator)
	for offset in search.opens {
		append(&offsets, offset)
	}
	slice.sort(offsets[:])
	bodies := sema.bodies_in(checked.new_session, checked.new_file)
	for declaration in syntax.tree(checked.new_file).decls {
		if syntax.holds_any(declaration, offsets[:]) {
			syntax.walk_with_bodies(&visitor, checked.new_file, declaration, bodies)
		}
	}
}

@(private = "file")
check_group :: proc(plan: ^refactor.Plan, checked: refactor.Checked_File, group: sema.Target) {
	Search :: struct {
		offset: int,
		found:  ^ast.Proc_Group,
	}
	search := Search{offset = refactor.new_offset(plan, group.path, group.offset)}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil || search.found != nil {
				return nil
			}
			if declaration, is_value := node.derived.(^ast.Value_Decl); is_value {
				for name, i in declaration.names {
					if name.pos.offset == search.offset && i < len(declaration.values) {
						search.found, _ = declaration.values[i].derived.(^ast.Proc_Group)
					}
				}
			}
			return visitor
		},
	}
	for declaration in syntax.tree(checked.new_file).decls {
		ast.walk(&visitor, declaration)
	}
	if search.found == nil {
		refactor.refusef(plan, "a procedure group cannot be read, in %s", refactor.place_of(plan.search, checked.old_file, group.offset))
		return
	}
	signatures := make([dynamic]string)
	for member in search.found.args {
		occurrence, is_found := sema.occurrence_at(checked.new_session, checked.new_file, member.end.offset - 1)
		type: ^sema.Type
		if is_found {
			type = sema.base_type(sema.type_of(checked.new_session, occurrence.symbol))
		}
		procedure: sema.Procedure
		is_procedure: bool
		if type != nil {
			procedure, is_procedure = type.variant.(sema.Procedure)
		}
		if !is_procedure {
			refactor.refusef(plan, "a member of a procedure group cannot be read, in %s", refactor.place_of(plan.search, checked.old_file, group.offset))
			return
		}
		builder := strings.builder_make()
		for parameter in procedure.parameters {
			strings.write_string(&builder, sema.text_of_type(checked.new_session, sema.type_of(checked.new_session, parameter)))
			strings.write_byte(&builder, ',')
		}
		signature := strings.to_string(builder)
		if slice.contains(signatures[:], signature) {
			refactor.refusef(plan, "two members of a procedure group would take the same arguments, in %s", refactor.place_of(plan.search, checked.old_file, group.offset))
			return
		}
		append(&signatures, signature)
	}
}
