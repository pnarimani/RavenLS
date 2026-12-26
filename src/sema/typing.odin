package sema

import "../syntax"
import "../trace"
import "core:odin/ast"
import "core:slice"
import "core:strings"

Open_Call :: struct {
	callee:   ^Symbol,
	argument: int,
	choices:  []Choice,
	best:     int,
}

Choice :: struct {
	symbol:    ^Symbol,
	type:      ^Type,
	parameter: int,
}

call_being_typed :: proc(session: ^Session, file: ^syntax.File, call: ^ast.Call_Expr, offset: int, allocator := context.allocator) -> (open: Open_Call, ok: bool) {
	trace.zone("sema: call being typed", file.path)
	c, in_program, path := visited_path(session, file, offset) or_return
	at, is_found := slice.linear_search(path, cast(^ast.Node)call)
	if !is_found {
		return
	}
	open.argument = argument_at(call, file.text, offset)
	if finding := in_program.package_.memo[call.expr]; finding != nil {
		open.callee = finding.symbol
	}
	resolution, is_resolved := in_program.package_.calls[call]
	if !is_resolved {
		return open, true
	}

	scope := scope_of_path(in_program, path[:at])
	receiver: ^Argument
	received: Argument
	if at > 0 {
		if received, ok = receiver_of(c, scope, path[at - 1]); ok {
			receiver = &received
		}
	}
	candidates := slice.clone(resolution.candidates, context.temp_allocator)
	if written := arguments_until(call, file.text, offset); written < len(call.args) {
		shorter := call^
		shorter.args = call.args[:written]
		arguments := collect_arguments(c, scope, &shorter, receiver)
		for &candidate in candidates {
			type := type_of_symbol(c, candidate.symbol) if candidate.symbol != nil else candidate.type
			position := candidate.position
			candidate = match_procedure(c, scope, candidate.symbol, dereferenced(type), arguments)
			candidate.position = position
		}
	}
	slice.sort_by(candidates, proc(a, b: Candidate) -> bool {
		return a.position < b.position
	})

	before := arguments_before(c, scope, call, receiver, open.argument)
	is_empty := open.argument >= len(call.args) || is_missing(call.args[open.argument])
	open.choices = make([]Choice, len(candidates), allocator)
	for candidate, i in candidates {
		procedure := variant_of(candidate.type, Procedure)
		open.choices[i] = {candidate.symbol, candidate.type, parameter_being_typed(procedure, before) if procedure != nil else -1}
		if i > 0 && is_likelier(candidate, open.choices[i], candidates[open.best], open.choices[open.best], is_empty, open.argument) {
			open.best = i
		}
	}
	return open, !c.is_aborted
}

@(private = "file")
receiver_of :: proc(c: ^Program, scope: ^Scope, parent: ^ast.Node) -> (receiver: Argument, ok: bool) {
	arrow := parent.derived.(^ast.Selector_Call_Expr) or_return
	selector := ast.unparen_expr(arrow.expr).derived.(^ast.Selector_Expr) or_return
	receiver.expression = selector.expr
	receiver.operand = check_value(c, scope, selector.expr)
	return receiver, receiver.operand.mode != .Type
}

@(private = "file")
arguments_until :: proc(call: ^ast.Call_Expr, text: string, offset: int) -> int {
	if syntax.is_closed(call, text) {
		return len(call.args)
	}
	end := strings.index_byte(text[offset:], '\n')
	if end < 0 {
		return len(call.args)
	}
	count := 0
	for argument in call.args {
		count += int(argument.pos.offset < offset + end)
	}
	return count
}

@(private = "file")
arguments_before :: proc(c: ^Program, scope: ^Scope, call: ^ast.Call_Expr, receiver: ^Argument, count: int) -> []Argument {
	arguments := make([dynamic]Argument, 0, len(call.args) + 2, context.temp_allocator)
	if receiver != nil {
		append(&arguments, receiver^)
	}
	for i in 0 ..< min(count, len(call.args)) {
		if is_missing(call.args[i]) {
			append(&arguments, Argument{})
			continue
		}
		single := call^
		single.args = call.args[i:][:1]
		append(&arguments, ..collect_arguments(c, scope, &single, nil))
	}
	current: Argument
	if count < len(call.args) {
		if pair, is_pair := call.args[count].derived.(^ast.Field_Value); is_pair {
			current.name, _ = pair.field.derived.(^ast.Ident)
		}
	}
	append(&arguments, current)
	return arguments[:]
}

@(private = "file")
parameter_being_typed :: proc(procedure: ^Procedure, arguments: []Argument) -> int {
	last := len(arguments) - 1
	if arguments[last].name == nil {
		for argument in arguments[:last] {
			if argument.name != nil {
				return -1
			}
		}
	}
	return parameter_of(procedure, arguments, last)
}

@(private = "file")
is_missing :: proc(expression: ^ast.Expr) -> bool {
	_, is_bad := expression.derived.(^ast.Bad_Expr)
	return is_bad
}

@(private = "file")
is_likelier :: proc(a: Candidate, a_choice: Choice, b: Candidate, b_choice: Choice, is_empty: bool, argument: int) -> bool {
	a_fits, b_fits := a.suitability != .Mismatch, b.suitability != .Mismatch
	if a_fits != b_fits {
		return a_fits
	}
	if a_has, b_has := a_choice.parameter >= 0, b_choice.parameter >= 0; a_has != b_has {
		return a_has
	}
	if a.fit != b.fit || !a_fits || is_empty && argument == 0 {
		return a.fit > b.fit
	}
	if !is_empty && a.suitability != b.suitability {
		return a.suitability > b.suitability
	}
	return !is_generic_candidate(a) && is_generic_candidate(b)
}
