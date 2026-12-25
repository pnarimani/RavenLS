package coroutines

import "../index"
import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:os"
import "core:strings"

@(private)
is_context :: proc(expression: ^ast.Expr) -> bool {
	implicit, is_implicit := expression.derived.(^ast.Implicit)
	return is_implicit && implicit.tok.kind == .Context
}

@(private = "file")
symbol_of :: proc(r: ^Reader, expression: ^ast.Expr) -> ^sema.Symbol {
	operand, _ := sema.operand_of_expression(r.session, r.file, expression)
	return operand.symbol
}

@(private)
local_variable :: proc(r: ^Reader, ident: ^ast.Ident) -> (variable: int, ok: bool) {
	symbol := symbol_of(r, ident)
	if !sema.is_on_the_stack(symbol) || symbol.ident == nil {
		return
	}
	return symbol.ident.pos.offset, true
}

@(private = "file")
read_through :: proc(r: ^Reader, parent, base: ^ast.Expr, touches: bool) {
	is_inside := sema.holding_of(r.session, r.file, parent, base) == .Inside
	if is_inside && !sema.carries_memory(r.session, sema.type_of_expression(r.session, r.file, parent)) {
		read(r, base, false)
	} else {
		read(r, base, touches || !is_inside)
	}
}

@(private)
read :: proc(r: ^Reader, expression: ^ast.Expr, touches := true) -> (origin: Origin) {
	if expression == nil {
		return
	}
	#partial switch node in expression.derived {
	case ^ast.Ident:
		variable, is_local := local_variable(r, node)
		if !is_local {
			return
		}
		r.body.reads[variable] += 1
		if touches {
			start, end := syntax.extent_of(node)
			append(&r.steps, Use{variable, node.name, start, end})
		}
		return {kind = .Variable, variable = variable}
	case ^ast.Paren_Expr:
		return read(r, node.expr, touches)
	case ^ast.Tag_Expr:
		return read(r, node.expr, touches)
	case ^ast.Selector_Expr:
		if is_context(node.expr) {
			return {kind = .Temporary_Allocator if node.field != nil && node.field.name == "temp_allocator" else .Other}
		}
		if base := symbol_of(r, node.expr); base == nil || base.kind != .Import {
			read_through(r, node, node.expr, touches)
		}
	case ^ast.Index_Expr:
		read(r, node.index)
		read_through(r, node, node.expr, touches)
	case ^ast.Matrix_Index_Expr:
		read(r, node.row_index)
		read(r, node.column_index)
		read_through(r, node, node.expr, touches)
	case ^ast.Slice_Expr:
		read(r, node.low)
		read(r, node.high)
		origin = read(r, node.expr, touches)
		if sema.holds_its_parts(sema.type_of_expression(r.session, r.file, node.expr)) {
			return address_of(r, node.expr, {})
		}
		return
	case ^ast.Deref_Expr:
		read(r, node.expr)
	case ^ast.Unary_Expr:
		inner := read(r, node.expr)
		if node.op.kind == .And && node.expr != nil {
			return address_of(r, node.expr, inner)
		}
	case ^ast.Binary_Expr:
		read_binary(r, node)
	case ^ast.Ternary_If_Expr:
		read(r, node.cond)
		append_choice(r, steps_of_expression(r, node.x), steps_of_expression(r, node.y))
	case ^ast.Ternary_When_Expr:
		read(r, node.x)
		read(r, node.y)
	case ^ast.Or_Else_Expr:
		origin = read(r, node.x, touches)
		append_choice(r, steps_of_expression(r, node.y), nil)
		return
	case ^ast.Or_Return_Expr:
		origin = read(r, node.expr, touches)
		append_leave(r, .Return, "")
		return
	case ^ast.Or_Branch_Expr:
		origin = read(r, node.expr, touches)
		label := ""
		if node.label != nil {
			if ident, is_ident := node.label.derived.(^ast.Ident); is_ident {
				label = ident.name
			}
		}
		append_leave(r, .Continue if node.token.kind == .Or_Continue else .Break, label)
		return
	case ^ast.Call_Expr:
		return read_call(r, node, node, nil, touches)
	case ^ast.Selector_Call_Expr:
		if node.call == nil {
			read(r, node.expr)
			return
		}
		receiver: ^ast.Expr
		if selector, is_selector := ast.unparen_expr(node.expr).derived.(^ast.Selector_Expr); is_selector {
			receiver = selector.expr
		}
		return read_call(r, node, node.call, receiver, touches)
	case ^ast.Comp_Lit:
		for element in node.elems {
			read(r, element)
		}
	case ^ast.Field_Value:
		return read(r, node.value, touches)
	case ^ast.Type_Assertion:
		return read(r, node.expr, touches)
	case ^ast.Type_Cast:
		return read(r, node.expr, touches)
	case ^ast.Auto_Cast:
		return read(r, node.expr, touches)
	case ^ast.Ellipsis:
		return read(r, node.expr, touches)
	}
	return
}

@(private = "file")
read_binary :: proc(r: ^Reader, node: ^ast.Binary_Expr) {
	#partial switch node.op.kind {
	case .Cmp_And, .Cmp_Or:
		read(r, node.left)
		append_choice(r, steps_of_expression(r, node.right), nil)
	case .Cmp_Eq, .Not_Eq:
		read(r, node.left, !is_nil(node.right))
		read(r, node.right, !is_nil(node.left))
	case:
		read(r, node.left)
		read(r, node.right)
	}
}

@(private = "file")
is_nil :: proc(expression: ^ast.Expr) -> bool {
	if expression == nil {
		return false
	}
	ident, is_ident := expression.derived.(^ast.Ident)
	return is_ident && ident.name == "nil"
}

@(private = "file")
steps_of_expression :: proc(r: ^Reader, expression: ^ast.Expr) -> []Step {
	outer := begin_steps(r)
	read(r, expression)
	return end_steps(r, outer)
}

@(private = "file")
append_choice :: proc(r: ^Reader, first, second: []Step) {
	if len(first) == 0 && len(second) == 0 {
		return
	}
	branch := new(Branch)
	branch.alternatives = make([][]Step, 2)
	branch.alternatives[0], branch.alternatives[1] = first, second
	branch.is_complete = true
	append(&r.steps, branch)
}

@(private = "file")
append_leave :: proc(r: ^Reader, kind: Leave_Kind, label: string) {
	outer := begin_steps(r)
	leave(r, kind, label)
	append_choice(r, end_steps(r, outer), nil)
}

@(private = "file")
address_of :: proc(r: ^Reader, place: ^ast.Expr, inner: Origin) -> Origin {
	storage := sema.storage_of(r.session, r.file, place)
	if !storage.is_through && !storage.is_entry && storage.holder != nil && storage.holder.kind == .Variable && storage.holder.ident != nil {
		if sema.is_on_the_stack(storage.holder) && !r.borrowed[storage.holder.ident.pos.offset] {
			return {kind = .Local_Address}
		}
		return {}
	}
	if element, is_element := ast.unparen_expr(place).derived.(^ast.Index_Expr); is_element && element.expr != nil {
		if ident, is_ident := element.expr.derived.(^ast.Ident); is_ident {
			if variable, is_local := local_variable(r, ident); is_local {
				return {kind = .Variable, variable = variable}
			}
		}
	}
	if _, is_deref := ast.unparen_expr(place).derived.(^ast.Deref_Expr); is_deref {
		return inner
	}
	return {}
}

@(private = "file")
is_allocator_name :: proc(name: string) -> bool {
	return strings.contains(name, "allocator") && !strings.contains(name, "temp") && !strings.contains(name, "scratch")
}

@(private = "file")
is_temporary_print :: proc(symbol: ^sema.Symbol, directory: string) -> bool {
	return os.base(directory) == "fmt" && (strings.has_prefix(symbol.name, "tprint") || strings.has_prefix(symbol.name, "ctprint"))
}

@(private = "file")
is_tagged_pause :: proc(symbol: ^sema.Symbol) -> bool {
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	return is_declaration && index.is_tagged(declaration.attributes[:], index.PAUSES_TAG)
}

@(private = "file")
procedure_of_symbol :: proc(r: ^Reader, symbol: ^sema.Symbol) -> (procedure: Procedure, ok: bool) {
	target := sema.procedure_symbol(r.session, symbol)
	if target == nil {
		return
	}
	literal := sema.literal_of(target) if target.node != nil else nil
	if literal != nil && target.file != nil {
		procedure = procedure_at(target.file, literal, target.name)
	} else {
		procedure.name = target.name
	}
	if target.package_ != nil {
		procedure.directory = target.package_.directory
	}
	procedure.is_pause = literal != nil && is_library(r.analysis.reach, procedure.directory) && is_tagged_pause(target)
	return procedure, true
}

@(private = "file")
procedure_of :: proc(r: ^Reader, expression: ^ast.Expr) -> (procedure: Procedure, ok: bool) {
	value := ast.unparen_expr(expression)
	if value == nil {
		return
	}
	if literal, is_literal := value.derived.(^ast.Proc_Lit); is_literal {
		return procedure_at(r.file, literal, ""), true
	}
	return procedure_of_symbol(r, symbol_of(r, value))
}

@(private = "file")
read_call :: proc(r: ^Reader, whole: ^ast.Expr, node: ^ast.Call_Expr, receiver: ^ast.Expr, touches: bool) -> (origin: Origin) {
	callee := ast.unparen_expr(node.expr)
	if callee == nil {
		return
	}
	if directive, is_directive := callee.derived.(^ast.Basic_Directive); is_directive {
		for argument in node.args {
			read(r, argument)
		}
		if directive.name == "panic" {
			leave(r, .Never)
		}
		return
	}
	operand, is_resolved := sema.operand_of_expression(r.session, r.file, callee)
	if operand.mode == .Type {
		for argument in node.args {
			origin = read(r, argument, touches)
		}
		return
	}
	if operand.mode == .Builtin {
		return read_builtin(r, node, sema.builtin_of(operand.symbol))
	}

	call := new(Call)
	call.start, call.end = syntax.extent_of(whole)
	call.is_unknown = !is_resolved
	candidates, group := sema.callees_of(r.session, r.file, node)
	callees := make([dynamic]Procedure)
	signature: ^sema.Procedure
	directory := ""
	if literal, is_literal := callee.derived.(^ast.Proc_Lit); is_literal {
		append(&callees, procedure_at(r.file, literal, ""))
	} else {
		if receiver == nil {
			read(r, callee)
		}
		call.is_unknown ||= len(candidates) == 0
		for candidate in candidates {
			if procedure, is_known := procedure_of_symbol(r, candidate.symbol); is_known {
				append(&callees, procedure)
				call.is_guard ||= sema.runs_later(r.session, candidate.symbol)
			} else {
				call.is_unknown = true
			}
		}
	}
	if call.is_unknown {
		clear(&callees)
	}
	call.callees = callees[:]
	if len(candidates) > 0 {
		if base := sema.base_type(candidates[0].type); base != nil {
			signature, _ = &base.variant.(sema.Procedure)
		}
	}
	call.leaves = signature != nil && signature.is_diverging
	if len(call.callees) > 0 {
		directory = call.callees[0].directory
		call.name = group.name if group != nil else call.callees[0].name
		call.role = role_of(r, call.name, directory)
	}
	read_arguments(r, call, node, receiver, signature)
	finish_call(r, call, candidates)
	append(&r.body.calls, call)
	append(&r.steps, call)
	if call.leaves {
		leave(r, .Never)
	}

	if call.role == .Allocator {
		return {kind = .Coroutine_Allocator}
	}
	if len(call.callees) == 1 && len(candidates) > 0 && is_temporary_print(sema.procedure_symbol(r.session, candidates[0].symbol), directory) {
		return {kind = .Temporary}
	}
	if call.allocator != nil {
		return {kind = .Allocated, with = &call.allocator.origin}
	}
	return
}

@(private = "file")
role_of :: proc(r: ^Reader, name, directory: string) -> Role {
	if is_library(r.analysis.reach, directory) {
		switch name {
		case "start":
			return .Start
		case "on_exit":
			return .On_Exit
		case "allocator":
			return .Allocator
		case "update", "destroy", "stop_everything":
			r.body.runs_coroutines = true
		}
		return .None
	}
	if os.base(directory) == "runtime" {
		switch name {
		case "delete", "free":
			return .Release
		case "free_all":
			return .Release_All
		}
	}
	return .None
}

@(private = "file")
read_arguments :: proc(r: ^Reader, call: ^Call, node: ^ast.Call_Expr, receiver: ^ast.Expr, signature: ^sema.Procedure) {
	arguments := make([dynamic]Argument)
	position := 0
	if receiver != nil {
		append(&arguments, argument_of(r, receiver, "", position, signature))
		position += 1
	}
	for given in node.args {
		value, name := given, ""
		if pair, is_pair := given.derived.(^ast.Field_Value); is_pair {
			value = pair.value
			if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
				name = ident.name
			}
		}
		if value == nil {
			continue
		}
		argument := argument_of(r, value, name, position, signature)
		position += int(name == "")
		if argument.parameter == 0 && (call.role == .Start || call.role == .On_Exit) {
			call.given, _ = procedure_of(r, value)
			call.given_start, call.given_end = argument.start, argument.end
		}
		if call.role == .None && takes_procedure(r, value) {
			call.is_unknown = true
		}
		append(&arguments, argument)
	}
	call.arguments = arguments[:]
}

@(private = "file")
takes_procedure :: proc(r: ^Reader, value: ^ast.Expr) -> bool {
	type := sema.base_type(sema.type_of_expression(r.session, r.file, value))
	if type == nil {
		return false
	}
	_, is_procedure := type.variant.(sema.Procedure)
	return is_procedure
}

@(private = "file")
argument_of :: proc(r: ^Reader, value: ^ast.Expr, name: string, position: int, signature: ^sema.Procedure) -> (argument: Argument) {
	argument.origin = read(r, value)
	argument.start, argument.end = syntax.extent_of(value)
	argument.parameter = -1
	if signature == nil {
		return
	}
	argument.parameter = sema.parameter_position(signature, name, position)
	if argument.parameter >= 0 {
		argument.name = signature.parameters[argument.parameter].name
	}
	return
}

@(private = "file")
finish_call :: proc(r: ^Reader, call: ^Call, candidates: []sema.Candidate) {
	for &argument in call.arguments {
		if is_allocator_name(argument.name) {
			call.allocator = &argument
		}
		call.has_owner ||= call.role == .Start && argument.name == "owner"
	}
	#partial switch call.role {
	case .Release:
		if len(call.arguments) == 1 && len(candidates) > 0 {
			call.releases_own = !has_allocator_inside(r, call)
		}
		call.allocator = nil
	case .Release_All:
		for &target in r.targets {
			if target.loop != nil {
				target.loop.is_released = true
			}
		}
		call.allocator = nil
	}
}

@(private = "file")
has_allocator_inside :: proc(r: ^Reader, call: ^Call) -> bool {
	callee := call.callees[0].name
	return strings.contains(callee, "dynamic_array") || strings.contains(callee, "map") || strings.contains(callee, "soa_dynamic")
}

@(private = "file")
read_builtin :: proc(r: ^Reader, node: ^ast.Call_Expr, builtin: sema.Builtin) -> (origin: Origin) {
	#partial switch builtin {
	case .Len, .Cap, .Size_Of, .Align_Of, .Offset_Of, .Type_Of, .Typeid_Of, .Type_Info_Of:
		for argument in node.args {
			read(r, argument, false)
		}
	case .Raw_Data:
		for argument in node.args {
			origin = read(r, argument)
		}
	case .Unreachable:
		leave(r, .Never)
	case:
		for argument in node.args {
			read(r, argument)
		}
	}
	return
}
