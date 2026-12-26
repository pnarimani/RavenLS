package pointer_parameters

import "../callers"
import "../refactor"
import "../request"
import "../sema"
import "../syntax"
import "../usages"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
LARGE :: 16 * 1024

Change :: struct {
	using callers: callers.Callers,
	analysis:      ^Analysis,
	at:            int,
	name:          string,
	separate:      u64,
	reads_first:   bool,
}

plan :: proc(change: ^Change, search: ^usages.Search, finding: Finding, analysis: ^Analysis = nil) -> (is_planned: bool) {
	ctx := search.ctx
	change.analysis = analysis if analysis != nil else new_analysis(search)
	change.name = finding.name
	change.reads_first = true
	clear(&search.unresolved)
	refactor.begin(&change.plan, search)
	file := usages.file_at(search, finding.path)
	if file == nil {
		refactor.refusef(change, "%s cannot be read", finding.path)
		return true
	}
	subject, is_known := usages.subject_at(search, file, finding.procedure)
	procedure, is_found := procedure_at_parameter(file, finding.parameter)
	if !is_known || !is_found {
		refactor.refusef(change, "the usages of '%s' cannot be found", finding.name)
		return true
	}
	change.subject = subject
	change.at = -1
	change.signature = slice.clone(procedure.parameters)
	for &parameter, i in change.signature {
		parameter.name = strings.clone(parameter.name)
		if parameter.ident != nil && parameter.ident.pos.offset == finding.parameter {
			change.at = i
		}
	}
	if change.at < 0 {
		refactor.refusef(change, "the parameter '%s' cannot be read", finding.name)
		return true
	}
	if subject.reach != .File && !request.take_turn(ctx) {
		return false
	}
	if callers.gather(change) && callers.for_each_file(change, change, change_declarations) && callers.for_each_file(change, change, change_calls) {
		callers.watch_calls(change)
		if !request.is_cancelled(ctx) {
			refactor.check(&change.plan)
		}
	}
	return !request.is_cancelled(ctx)
}

@(private)
new_analysis :: proc(search: ^usages.Search) -> ^Analysis {
	analysis := new(Analysis)
	analysis^ = {
		odin_root = strings.clone(search.view.settings.odin_root),
		summaries = make(map[sema.Target]Effect),
		running   = make([dynamic]Frame),
	}
	return analysis
}

@(private = "file")
procedure_at_parameter :: proc(file: ^syntax.File, parameter: int) -> (procedure: callers.Procedure, ok: bool) {
	path := refactor.path_around(file, parameter, parameter)
	#reverse for node, i in path {
		if _, is_literal := node.derived.(^ast.Proc_Lit); is_literal {
			procedure, _ = callers.procedure_at(path, i) or_return
			return procedure, true
		}
	}
	return
}

@(private = "file")
change_declarations :: proc(change: ^Change, work: ^callers.File_Work, data: ^Change) {
	for declaration in work.declarations {
		change_declaration(change, work, declaration)
		if change.reason != "" {
			return
		}
	}
}

@(private = "file")
change_calls :: proc(change: ^Change, work: ^callers.File_Work, data: ^Change) {
	for call in work.calls {
		change_call(change, work, call)
		if change.reason != "" {
			return
		}
	}
}

@(private = "file")
change_declaration :: proc(change: ^Change, work: ^callers.File_Work, declaration: callers.Found_Declaration) {
	procedure := declaration.procedure
	offset := procedure.name.pos.offset
	if problem, is_refused := callers.declaration_problem(procedure, declaration.path).?; is_refused {
		callers.refuse_declaration(change, work, offset, problem)
		return
	}
	if change.at >= len(procedure.parameters) || procedure.parameters[change.at].name != change.name {
		callers.refuse_declaration(change, work, offset, fmt.aprintf("another variant of '%s' has other parameters", procedure.name.name))
		return
	}
	parameter := procedure.parameters[change.at]
	name := callers.identifier_of(parameter.ident)
	pointer, is_pointer := parameter.field.type.derived.(^ast.Pointer_Type)
	if name == nil || !is_pointer || parameter.field.flags != {} || !keeps_its_own_signature(procedure.declaration, procedure.literal) {
		callers.refuse_declaration(change, work, offset, fmt.aprintf("'%s' is declared in a way that cannot be changed", change.name))
		return
	}
	uses, is_only_read := read_only_uses(work.session, work.file, procedure.literal, name)
	if !is_only_read {
		callers.refuse_declaration(change, work, name.pos.offset, fmt.aprintf("'%s' needs to be a pointer", change.name))
		return
	}
	body, is_read := body_of(change.analysis, work.session, work.file, procedure.literal)
	if !is_read {
		callers.refuse_declaration(change, work, offset, "the procedure cannot be read")
		return
	}
	offsets := make([dynamic]int, 0, len(uses))
	for use in uses {
		append(&offsets, use.start)
	}
	slice.sort(offsets[:])
	verdict := judge_body(body, offsets[:])
	if !verdict.is_still {
		callers.refuse_declaration(change, work, name.pos.offset, fmt.aprintf("what '%s' points at may change while it is read", change.name))
		return
	}
	if verdict.writes && is_large(work, name) {
		callers.refuse_declaration(change, work, name.pos.offset, fmt.aprintf("'%s' is too large to copy", change.name))
		return
	}
	change.separate |= verdict.separate
	change.reads_first &&= verdict.reads_first
	change_type(change, work, parameter, pointer)
	for use in uses {
		#reverse for node in use.path[:len(use.path) - 1] {
			if _, is_paren := node.derived.(^ast.Paren_Expr); is_paren {
				continue
			}
			if dereference, is_dereference := node.derived.(^ast.Deref_Expr); is_dereference {
				refactor.replace(&change.plan, work.file, dereference.op.pos.offset, dereference.op.pos.offset + 1, "")
			}
			break
		}
	}
}

@(private = "file")
is_large :: proc(work: ^callers.File_Work, name: ^ast.Ident) -> bool {
	declared := sema.occurrences_at(work.session, work.file, {name.pos.offset}, context.temp_allocator)
	if len(declared) == 0 || declared[0].symbol == nil {
		return true
	}
	type := sema.base_type(sema.type_of(work.session, declared[0].symbol))
	if type == nil {
		return true
	}
	pointer, is_pointer := type.variant.(sema.Pointer)
	if !is_pointer {
		return true
	}
	size, is_known := sema.size_of_values(work.session, pointer.element)
	return !is_known || size > LARGE
}

@(private = "file")
change_type :: proc(change: ^Change, work: ^callers.File_Work, parameter: callers.Parameter, pointer: ^ast.Pointer_Type) {
	code := work.file.text
	field := parameter.field
	if len(field.names) == 1 {
		refactor.replace(&change.plan, work.file, field.type.pos.offset, pointer.elem.pos.offset, "")
		return
	}
	pointed := code[field.type.pos.offset:field.type.end.offset]
	value := code[pointer.elem.pos.offset:pointer.elem.end.offset]
	written := strings.builder_make()
	for expression, i in field.names {
		start, end := syntax.extent_of(expression)
		strings.write_string(&written, code[start:end])
		is_last_of_type := i + 1 == len(field.names) || i + 1 == parameter.name_at || i == parameter.name_at
		if !is_last_of_type {
			strings.write_string(&written, ", ")
			continue
		}
		fmt.sbprintf(&written, ": %s", value if i == parameter.name_at else pointed)
		if i + 1 < len(field.names) {
			strings.write_string(&written, ", ")
		}
	}
	first, _ := syntax.extent_of(field.names[0])
	refactor.replace(&change.plan, work.file, first, field.type.end.offset, strings.to_string(written))
}

@(private = "file")
change_call :: proc(change: ^Change, work: ^callers.File_Work, found: callers.Found_Call) {
	is_ours, is_read := callers.read_call(change, work, found)
	if !is_read || !is_ours {
		return
	}
	offset := found.call.pos.offset
	call, path, is_resolved := resolved_call(work, found.call)
	if !is_resolved {
		callers.refuse_declaration(change, work, offset, "a call cannot be read")
		return
	}
	arguments := callers.read_arguments(work.session, work.file, call)
	for argument, at in arguments {
		covers := argument.name == "" && argument.count > 1 && argument.slot <= change.at && change.at < argument.slot + argument.count
		if covers {
			callers.refuse_declaration(change, work, offset, fmt.aprintf("one value of a call is the argument of '%s'", change.name))
			return
		}
		if callers.parameter_of(change.signature, argument) == change.at {
			change_argument(change, work, found, path, arguments, at)
			return
		}
	}
	callers.refuse_declaration(change, work, offset, fmt.aprintf("a call gives no argument for '%s'", change.name))
}

@(private = "file")
change_argument :: proc(change: ^Change, work: ^callers.File_Work, found: callers.Found_Call, path: []^ast.Node, arguments: []callers.Argument, at: int) {
	value := arguments[at].value
	offset := value.pos.offset
	bare := ast.unparen_expr(value)
	if ident, is_ident := bare.derived.(^ast.Ident); is_ident && ident.name == "nil" {
		callers.refuse_declaration(change, work, offset, "a call passes 'nil'")
		return
	}
	if !is_pointer_to_parameter(change, work, found, value) {
		callers.refuse_declaration(change, work, offset, "an argument is not a pointer to the type of the parameter")
		return
	}
	caller, is_read := body_around(change.analysis, work, path)
	if !is_read {
		callers.refuse_declaration(change, work, offset, "a call is outside of a procedure")
		return
	}
	for argument, i in arguments {
		if i != at && writes_anything(caller, argument.value) {
			callers.refuse_declaration(change, work, offset, "another argument of a call may change the value")
			return
		}
	}
	if change.separate != 0 && !are_separate(change, caller, arguments, at) {
		callers.refuse_declaration(change, work, offset, "the procedure writes to something that the argument could be")
		return
	}
	address, is_address := bare.derived.(^ast.Unary_Expr)
	is_address &&= address.op.kind == .And
	if !change.reads_first && !(is_address && is_never_nil(caller, address.expr)) {
		callers.refuse_declaration(change, work, offset, "a call passes a pointer, which the procedure may not read")
		return
	}
	if is_address {
		if reads_map(work, address.expr) {
			callers.refuse_declaration(change, work, offset, "a call passes the address of a map entry, which may be nil")
			return
		}
		refactor.replace(&change.plan, work.file, address.op.pos.offset, address.expr.pos.offset, "")
		return
	}
	#partial switch _ in value.derived {
	case ^ast.Ident, ^ast.Selector_Expr, ^ast.Index_Expr, ^ast.Matrix_Index_Expr, ^ast.Call_Expr, ^ast.Selector_Call_Expr, ^ast.Paren_Expr, ^ast.Deref_Expr, ^ast.Slice_Expr, ^ast.Type_Assertion:
		refactor.replace(&change.plan, work.file, value.end.offset, value.end.offset, "^")
	case:
		refactor.replace(&change.plan, work.file, offset, offset, "(")
		refactor.replace(&change.plan, work.file, value.end.offset, value.end.offset, ")^")
	}
}

@(private = "file")
resolved_call :: proc(work: ^callers.File_Work, written: ^ast.Call_Expr) -> (call: ^ast.Call_Expr, path: []^ast.Node, ok: bool) {
	if !sema.resolve_between(work.session, work.file, written.pos.offset, written.end.offset) {
		return
	}
	path = sema.path_in(work.session, work.file, written.open.offset)
	#reverse for node in path {
		found := node.derived.(^ast.Call_Expr) or_continue
		if found.open.offset == written.open.offset {
			return found, path, true
		}
	}
	return
}

@(private = "file")
body_around :: proc(analysis: ^Analysis, work: ^callers.File_Work, path: []^ast.Node) -> (body: ^Body, ok: bool) {
	#reverse for node in path {
		literal := node.derived.(^ast.Proc_Lit) or_continue
		return body_of(analysis, work.session, work.file, literal)
	}
	return
}

@(private = "file")
writes_anything :: proc(body: ^Body, expression: ^ast.Expr) -> bool {
	Search :: struct {
		body:  ^Body,
		found: bool,
	}
	search := Search{body = body}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil || search.found {
				return nil
			}
			#partial switch value in node.derived {
			case ^ast.Proc_Lit:
				return nil
			case ^ast.Selector_Call_Expr:
				search.found = true
			case ^ast.Call_Expr:
				search.found = !changes_nothing(search.body, value)
			}
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, body.file, expression, sema.bodies_in(body.session, body.file))
	return search.found
}

@(private = "file")
is_never_nil :: proc(body: ^Body, expression: ^ast.Expr) -> bool {
	if _, is_literal := ast.unparen_expr(expression).derived.(^ast.Comp_Lit); is_literal {
		return true
	}
	holder, hops := place_of(body, expression)
	return holder != nil && hops == 0
}

@(private = "file")
are_separate :: proc(change: ^Change, caller: ^Body, arguments: []callers.Argument, at: int) -> bool {
	own := variable_of(caller, arguments[at].value)
	if own == nil {
		return false
	}
	for i in 0 ..< min(len(change.signature), 64) {
		if change.separate & (1 << u64(i)) == 0 {
			continue
		}
		is_found := false
		for argument in arguments {
			if argument.count != 1 || callers.parameter_of(change.signature, argument) != i {
				continue
			}
			other := variable_of(caller, argument.value)
			is_found = other != nil && other != own
		}
		if !is_found {
			return false
		}
	}
	return true
}

@(private = "file")
variable_of :: proc(body: ^Body, argument: ^ast.Expr) -> ^sema.Symbol {
	place: ^ast.Expr
	#partial switch node in ast.unparen_expr(argument).derived {
	case ^ast.Unary_Expr:
		if node.op.kind == .And {
			place = node.expr
		}
	case ^ast.Slice_Expr:
		if type := type_of(body, node.expr); type != nil && sema.holds_its_parts(type) {
			place = node.expr
		}
	}
	if place == nil {
		return nil
	}
	holder, hops := place_of(body, place)
	return holder if hops == 0 else nil
}

@(private = "file")
is_pointer_to_parameter :: proc(change: ^Change, work: ^callers.File_Work, found: callers.Found_Call, value: ^ast.Expr) -> bool {
	call := sema.call_at(work.session, work.file, found.call.open.offset + 1)
	if len(call.candidates) == 0 {
		return false
	}
	signature := sema.base_type(sema.type_of(work.session, call.candidates[0].symbol))
	if signature == nil {
		return false
	}
	procedure := signature.variant.(sema.Procedure) or_return
	if change.at >= len(procedure.parameters) {
		return false
	}
	expected := sema.base_type(sema.type_of(work.session, procedure.parameters[change.at]))
	given := sema.base_type(sema.type_between(work.session, work.file, value.pos.offset, value.end.offset))
	if expected == nil || given == nil {
		return false
	}
	wanted := expected.variant.(sema.Pointer) or_return
	passed := given.variant.(sema.Pointer) or_return
	return sema.is_same_type(work.session, wanted.element, passed.element) || sema.is_subtype_of(work.session, passed.element, wanted.element)
}

@(private = "file")
reads_map :: proc(work: ^callers.File_Work, expression: ^ast.Expr) -> bool {
	current := expression
	for current != nil {
		#partial switch node in current.derived {
		case ^ast.Paren_Expr:
			current = node.expr
		case ^ast.Selector_Expr:
			current = node.expr
		case ^ast.Index_Expr:
			type := sema.base_type(sema.type_between(work.session, work.file, node.expr.pos.offset, node.expr.end.offset))
			if type == nil {
				return true
			}
			if _, is_map := type.variant.(sema.Map); is_map {
				return true
			}
			current = node.expr
		case:
			return false
		}
	}
	return false
}
