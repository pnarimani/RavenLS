package rename

import "../../request"
import "../../sema"
import "../../snapshot"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:slice"

@(private)
check_names :: proc(plan: ^Plan) {
	subject := plan.subject
	switch {
	case subject.is_package:
		check_program(plan)
	case subject.kind == .Import || subject.kind == .Library || subject.standing.relation == .Itself:
		check_package(plan)
	case subject.kind == .Label:
		check_labels(plan)
		check_scopes(plan)
	case subject.kind == .Field || .Enum_Value in subject.flags:
		check_members(plan)
		check_identical_structs(plan)
	case:
		check_scopes(plan)
	}
}

@(private = "file")
refuse_declared :: proc(plan: ^Plan, file: ^syntax.File, offset: int) {
	refuse(plan, fmt.aprintf("%q is already declared in %s", plan.new_name, place_of(plan.search, file, offset)))
}

@(private = "file")
refuse_hidden :: proc(plan: ^Plan, session: ^sema.Session, symbol: ^sema.Symbol) {
	site, is_declared := sema.declaration_of(session, symbol)
	if !is_declared || symbol.kind == .Builtin {
		refuse(plan, fmt.aprintf("%q would hide the builtin of that name", plan.new_name))
		return
	}
	refuse(plan, fmt.aprintf("%q is already declared in %s and would be hidden", plan.new_name, place_of(plan.search, site.file, site.start)))
}

@(private = "file")
check_package :: proc(plan: ^Plan) {
	search, subject := plan.search, plan.subject
	is_only_in_file := subject.kind == .Import || subject.kind == .Library || subject.standing.visibility == .File
	mentioning, is_complete := snapshot.files_mentioning(search.view, plan.new_name)
	if !is_complete {
		refuse(plan, INCOMPLETE)
		return
	}
	for mention in mentioning {
		path := mention.path
		if os.dir(path) != subject.directory {
			continue
		}
		file := usages.file_at(search, path)
		if file == nil {
			continue
		}
		if offset, is_declared := sema.declaration_in_file(usages.session_for(search, file), file, plan.new_name, only_of_package = is_only_in_file && path != subject.path); is_declared {
			refuse_declared(plan, file, offset)
			return
		}
	}
	for target in subject.declarations {
		file := usages.file_at(search, target.path)
		session := usages.session_for(search, file)
		if hidden := sema.name_in_the_way(session, file, target.offset, plan.new_name); hidden != nil && !(subject.kind == .Library && hidden.kind == .Library) {
			refuse_hidden(plan, session, hidden)
		}
	}
}

@(private = "file")
check_scopes :: proc(plan: ^Plan) {
	search := plan.search
	for target in plan.subject.declarations {
		file := usages.file_at(search, target.path)
		session := usages.session_for(search, file)
		if hidden := sema.name_in_the_way(session, file, target.offset, plan.new_name); hidden != nil {
			if site, is_declared := sema.declaration_of(session, hidden); is_declared && site.file == file && is_beside(session, file, target.offset, site.start) {
				refuse_declared(plan, file, site.start)
			} else {
				refuse_hidden(plan, session, hidden)
			}
			return
		}
		if offset, is_declared := declared_with_parameter(session, file, target.offset, plan.new_name); is_declared {
			refuse_declared(plan, file, offset)
			return
		}
	}
}

@(private = "file")
is_beside :: proc(session: ^sema.Session, file: ^syntax.File, offset, other: int) -> bool {
	first, _ := sema.occurrence_at(session, file, offset, context.temp_allocator)
	second, _ := sema.occurrence_at(session, file, other, context.temp_allocator)
	return first.symbol != nil && second.symbol != nil && first.symbol.scope == second.symbol.scope
}

@(private = "file")
declared_with_parameter :: proc(session: ^sema.Session, file: ^syntax.File, offset: int, name: string) -> (declared: int, ok: bool) {
	occurrence, _ := sema.occurrence_at(session, file, offset, context.temp_allocator)
	if occurrence.symbol == nil || occurrence.symbol.kind != .Parameter && .Polymorphic not_in occurrence.symbol.flags {
		return
	}
	#reverse for node, i in occurrence.path {
		if record, is_record := node.derived.(^ast.Struct_Type); is_record {
			return name_in_list(record.fields, name)
		}
		signature, is_signature := node.derived.(^ast.Proc_Type)
		if !is_signature {
			continue
		}
		for list in ([]^ast.Field_List{signature.params, signature.results}) {
			if found, is_found := name_in_list(list, name); is_found {
				return found, true
			}
		}
		if .Result not_in occurrence.symbol.flags || i == 0 {
			return
		}
		literal := occurrence.path[i - 1].derived.(^ast.Proc_Lit) or_return
		for found in sema.occurrences_of(session, file, name, context.temp_allocator) {
			if sema.is_target(session, found.symbol, {file.path, found.start}) && is_directly_in_body(found.path, literal) {
				return found.start, true
			}
		}
		return
	}
	return
}

@(private = "file")
is_directly_in_body :: proc(path: []^ast.Node, literal: ^ast.Proc_Lit) -> bool {
	position := -1
	for node, i in path {
		if node == literal {
			position = i
		}
	}
	return position >= 0 && len(path) == position + 4 && value_declaration_in(path[position:]) != nil
}

@(private = "file")
name_in_list :: proc(list: ^ast.Field_List, name: string) -> (offset: int, ok: bool) {
	if list == nil {
		return
	}
	for field in list.list {
		for expression in field.names {
			#partial switch node in expression.derived {
			case ^ast.Ident:
				if node.name == name {
					return node.pos.offset, true
				}
			case ^ast.Poly_Type:
				if node.type != nil && node.type.name == name {
					return node.type.pos.offset, true
				}
			}
		}
	}
	return
}

@(private = "file")
check_labels :: proc(plan: ^Plan) {
	search := plan.search
	file := usages.file_at(search, plan.subject.path)
	session := usages.session_for(search, file)
	own, _ := sema.occurrence_at(session, file, plan.subject.declarations[0].offset, context.temp_allocator)
	for found in sema.occurrences_of(session, file, plan.new_name, context.temp_allocator) {
		if found.symbol != nil && found.symbol.kind == .Label && len(own.path) > 0 && own.path[0] == found.path[0] {
			refuse_declared(plan, file, found.start)
			return
		}
	}
}

@(private = "file")
Holders :: struct {
	plan:    ^Plan,
	waiting: [dynamic]sema.Target,
	seen:    [dynamic]sema.Target,
}

@(private = "file")
check_members :: proc(plan: ^Plan) {
	search := plan.search
	holders := Holders {
		plan    = plan,
		waiting = make([dynamic]sema.Target),
		seen    = make([dynamic]sema.Target),
	}
	for target in plan.subject.declarations {
		file := usages.file_at(search, target.path)
		session := usages.session_for(search, file)
		occurrence, _ := sema.occurrence_at(session, file, target.offset, context.temp_allocator)
		check_record(&holders, session, file, occurrence.path)
	}
	for len(holders.waiting) > 0 && plan.reason == "" {
		target := pop(&holders.waiting)
		file := usages.file_at(search, target.path)
		holder, is_known := usages.subject_at(search, file, target.offset, .Name)
		if !is_known {
			continue
		}
		if !usages.visit(search, &holder, &holders, visit_holder) {
			return
		}
	}
}

@(private = "file")
visit_holder :: proc(usage: ^usages.Usage, holders: ^Holders) {
	if len(usage.path) < 2 {
		return
	}
	#reverse for node, i in usage.path[:len(usage.path) - 1] {
		#partial switch parent in node.derived {
		case ^ast.Selector_Expr, ^ast.Pointer_Type, ^ast.Paren_Expr, ^ast.Call_Expr:
		case ^ast.Field:
			if .Using in parent.flags {
				check_record(holders, usage.session, usage.file, usage.path[:i + 1])
			}
			return
		case ^ast.Value_Decl:
			if usage.role != .Declaration {
				wait_for(holders, usage.file, parent)
			}
			return
		case:
			return
		}
	}
}

@(private = "file")
wait_for :: proc(holders: ^Holders, file: ^syntax.File, declaration: ^ast.Value_Decl) {
	if declaration.is_mutable || len(declaration.names) == 0 {
		return
	}
	target := sema.Target{file.path, declaration.names[0].pos.offset}
	if !slice.contains(holders.seen[:], target) {
		target.path = fmt.aprint(file.path)
		append(&holders.seen, target)
		append(&holders.waiting, target)
	}
}

@(private = "file")
check_record :: proc(holders: ^Holders, session: ^sema.Session, file: ^syntax.File, path: []^ast.Node) {
	plan := holders.plan
	#reverse for node, i in path {
		#partial switch record in node.derived {
		case ^ast.Struct_Type, ^ast.Enum_Type, ^ast.Bit_Field_Type:
			type := sema.type_of_expression(session, file, node)
			if member := sema.member_named(session, type, plan.new_name); member != nil {
				if site, is_declared := sema.declaration_of(session, member); is_declared {
					refuse_declared(plan, site.file, site.start)
				}
				return
			}
			if structure, is_structure := node.derived.(^ast.Struct_Type); is_structure {
				if offset, is_parameter := name_in_list(structure.poly_params, plan.new_name); is_parameter {
					refuse_declared(plan, file, offset)
					return
				}
			}
			if i > 0 {
				if declaration, is_named := path[i - 1].derived.(^ast.Value_Decl); is_named {
					wait_for(holders, file, declaration)
				}
			}
			return
		}
	}
}

@(private)
is_cancelled :: proc(plan: ^Plan) -> bool {
	return request.is_cancelled(plan.search.ctx)
}
