package invert_if

import "../../request"
import "../../sema"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Exit :: struct {
	text:   string,
	copied: ^ast.Stmt,
}

@(private)
exit_of :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings) -> (exit: Exit, ok: bool) {
	if around.block == nil && !around.is_else_if {
		return
	}
	body := body_of(ctx.file.text, choice.body) or_return
	count := len(body.statements)
	if count == 0 || count == 1 && is_jump(body.statements[0]) {
		return
	}
	switch {
	case len(around.following) == 1 && is_jump(around.following[0]):
		return {copied = around.following[0]}, true
	case len(around.following) > 0:
		return
	case around.tail == .Loop:
		exit.text = "continue"
	case around.tail == .Procedure && !has_results(around.procedure) && !is_diverging(around.procedure):
		exit.text = "return"
	case:
		return
	}
	return exit, source_of(ctx, body.statements[count - 1]) != exit.text
}

@(private)
plan_exit :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, exit: Exit) -> (plan: Plan) {
	code := ctx.file.text
	body, _ := body_of(code, choice.body)
	close_line := code[body.end:line_end(code, body.end)]
	switch {
	case choice.label != nil:
		return {problem = "the 'if' has a label"}
	case choice.statement.state_flags != {}:
		return {problem = "the directive in front of the 'if' would no longer cover its body"}
	case !around.is_else_if && !starts_line(code, choice.start):
		return {problem = "the 'if' shares its line with other code"}
	case !body.is_tidy || !is_trivia(close_line):
		return {problem = "a brace of the 'if' shares its line with other code"}
	}
	if name, is_deferred := deferred_call_in(ctx, choice.statement, {choice.init, choice.condition}); is_deferred {
		return {problem = fmt.aprintf("'%s' runs more code at the end of the 'if'", name)}
	}
	copies := exit.copied != nil && !never_continues(ctx, body.statements[len(body.statements) - 1])
	moves_exit := exit.copied != nil && !copies && !around.is_else_if
	hoisted: ^ast.Stmt
	if plan.problem = check_exit(ctx, choice, around, exit, body, copies, &hoisted); plan.problem != "" {
		return
	}

	nl := newline_of(code)
	base := indentation(code, choice.start)
	unit := indent_unit(code, base, body)
	outer := strings.concatenate({base, unit}) if around.is_else_if else base
	inner := strings.concatenate({outer, unit})

	end := body.end
	jump := exit.text
	is_segment := false
	if moves_exit {
		from := next_line(code, body.end)
		copied_end := syntax.last_offset(exit.copied)
		to := line_end(code, copied_end)
		if !starts_line(code, exit.copied.pos.offset) || !is_trivia(code[copied_end:to]) {
			return {problem = "the code after the 'if' shares its line with other code"}
		}
		for from < to && is_blank(code[from:line_end(code, from)]) {
			from = next_line(code, from)
		}
		jump = reindented(code, from, to, base, inner)
		is_segment = from < line_start(code, exit.copied.pos.offset) || to != copied_end
		if !is_segment {
			jump = strings.trim_left_space(jump)
		}
		end = to
	} else if exit.copied != nil {
		jump = reindented(code, exit.copied.pos.offset, syntax.last_offset(exit.copied), indentation(code, exit.copied.pos.offset), inner)
	}

	header := header_of(ctx, choice, body, hoisted != nil)
	b := strings.builder_make()
	if around.is_else_if {
		strings.write_string(&b, "{")
		strings.write_string(&b, nl)
		strings.write_string(&b, outer)
	}
	if hoisted != nil {
		strings.write_string(&b, source_of(ctx, hoisted))
		strings.write_string(&b, nl)
		strings.write_string(&b, outer)
	}
	strings.write_string(&b, header)
	is_one_line := body.is_inline && !is_segment && strings.index_byte(jump, '\n') < 0
	switch {
	case is_one_line && body.is_do:
		fmt.sbprintf(&b, "do %s", jump)
	case is_one_line:
		fmt.sbprintf(&b, "{{ %s }}", jump)
	case:
		strings.write_string(&b, "{")
		strings.write_string(&b, body.head)
		strings.write_string(&b, nl)
		if !is_segment {
			strings.write_string(&b, inner)
		}
		fmt.sbprintf(&b, "%s%s%s}}", jump, nl, outer)
	}
	if !around.is_else_if {
		strings.write_string(&b, close_line)
		end = max(end, body.end + len(close_line))
	}
	strings.write_string(&b, nl)
	if body.is_inline {
		strings.write_string(&b, outer)
		strings.write_string(&b, code[body.from:body.to])
	} else {
		strings.write_string(&b, reindented(code, body.from, body.to, strings.concatenate({base, unit}), outer))
	}
	if around.is_else_if {
		fmt.sbprintf(&b, "%s%s}}", nl, base)
	}
	return {edit = {choice.start, end, strings.to_string(b)}}
}

@(private)
header_of :: proc(ctx: ^request.Context, choice: Choice, body: Body, without_init := false) -> string {
	code := ctx.file.text
	condition := choice.condition
	before := choice.init.pos.offset if without_init else condition.pos.offset
	return strings.concatenate({code[choice.start:before], negated_condition(ctx, condition), code[condition.end.offset:body.start]})
}

@(private = "file")
check_exit :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, exit: Exit, body: Body, copies: bool, hoisted: ^^ast.Stmt) -> string {
	moved := changes_of(body.statements)
	if moved.uses {
		return "the 'using' in the body would reach further"
	}
	declared := init_names(choice.init)
	in_body := mentioned_in(body.statements)
	in_exit: Mentions
	if exit.copied != nil {
		mention(&in_exit, exit.copied)
		if returned, is_return := exit.copied.derived.(^ast.Return_Stmt); is_return && len(returned.results) == 0 {
			for name in result_names(around.procedure) {
				in_exit[name] = 0
			}
		}
	}
	is_needed := false
	for name in declared {
		if name.name in in_exit {
			return fmt.aprintf("the code after the 'if' uses '%s', which the 'if' declares", name.name)
		}
		is_needed ||= name.name in in_body
	}
	if is_needed {
		hoisted^ = choice.init
		append(&moved.names, ..declared[:])
		for name, i in moved.names {
			for other in moved.names[:i] {
				if other.name == name.name {
					return fmt.aprintf("'%s' is declared twice", name.name)
				}
			}
		}
	}
	is_followed := copies && !around.is_else_if
	if problem := check_names(ctx, choice, around, moved.names[:], in_exit, is_followed); problem != "" {
		return problem
	}
	if is_followed && moved.sets_context && reads_context(exit.copied) {
		return "the 'context' the body sets would reach the 'return'"
	}
	if is_followed && reads_values(exit.copied, around.procedure) && (moved.defers || has_deferred_statement(ctx, choice, body.statements)) {
		return "a 'defer' in the body would run after the result of the 'return' is computed"
	}
	return ""
}

@(private)
has_deferred_statement :: proc(ctx: ^request.Context, choice: Choice, statements: []^ast.Stmt) -> bool {
	nodes := make([dynamic]^ast.Node, 0, len(statements))
	for statement in statements {
		append(&nodes, statement)
	}
	_, is_deferred := deferred_call_in(ctx, choice.statement, nodes[:])
	return is_deferred
}

@(private)
check_names :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, moved: []Declared, later: Mentions, is_followed: bool, leaving: []^ast.Stmt = nil) -> string {
	if len(moved) == 0 || around.block == nil {
		return later_uses(moved, later, is_followed)
	}
	existing := make(map[string]bool)
	neighbours := changes_of_others(around.scope, leaving if leaving != nil else {choice.statement})
	for name in neighbours.names {
		existing[name.name] = true
	}
	has_using := neighbours.uses || has_using_parameter(around.procedure)
	at := around.scope_at + 1
	if clause, is_clause := choice.path[around.scope_at].derived.(^ast.Case_Clause); is_clause && at >= 3 {
		if switched, is_typed := choice.path[at - 3].derived.(^ast.Type_Switch_Stmt); is_typed && clause != nil && switched.tag != nil {
			if tag, is_tag := switched.tag.derived.(^ast.Assign_Stmt); is_tag {
				for name in tag.lhs {
					if ident, is_ident := name.derived.(^ast.Ident); is_ident {
						existing[ident.name] = true
					}
				}
			}
		}
	}
	if at >= 2 && around.procedure != nil && cast(^ast.Node)around.procedure == choice.path[at - 2] {
		for name in result_names(around.procedure) {
			existing[name] = true
		}
	}
	elsewhere: Mentions
	is_read := false
	for name in moved {
		if name.name in existing {
			return fmt.aprintf("'%s' is already declared where the body would move to", name.name)
		}
		if has_using && sema.name_in_the_way(&ctx.resolver, ctx.file, choice.start, name.name) != nil {
			return fmt.aprintf("'%s' may already name something here", name.name)
		}
		if !name.is_constant {
			continue
		}
		if !is_read {
			elsewhere = mentioned_in(around.scope, choice.statement)
			mention(&elsewhere, choice.condition)
			is_read = true
		}
		if name.name in elsewhere {
			return fmt.aprintf("other code would see the constant '%s' of the body", name.name)
		}
	}
	return later_uses(moved, later, is_followed)
}

@(private = "file")
later_uses :: proc(moved: []Declared, later: Mentions, is_followed: bool) -> string {
	for name in moved {
		if (is_followed || name.is_constant) && name.name in later {
			return fmt.aprintf("the code after the 'if' uses another '%s'", name.name)
		}
	}
	return ""
}

@(private = "file")
changes_of_others :: proc(statements, leaving: []^ast.Stmt) -> Scope_Changes {
	others := make([dynamic]^ast.Stmt, 0, len(statements))
	for statement in statements {
		if !slice.contains(leaving, statement) {
			append(&others, statement)
		}
	}
	return changes_of(others[:])
}

@(private = "file")
has_using_parameter :: proc(procedure: ^ast.Proc_Lit) -> bool {
	if procedure == nil || procedure.type == nil || procedure.type.params == nil {
		return false
	}
	for field in procedure.type.params.list {
		if .Using in field.flags {
			return true
		}
	}
	return false
}

@(private = "file")
result_names :: proc(procedure: ^ast.Proc_Lit) -> []string {
	names := make([dynamic]string)
	if has_results(procedure) {
		for field in procedure.type.results.list {
			for name in field.names {
				if ident, is_ident := name.derived.(^ast.Ident); is_ident {
					append(&names, ident.name)
				}
			}
		}
	}
	return names[:]
}

@(private)
init_names :: proc(init: ^ast.Stmt) -> [dynamic]Declared {
	if init == nil {
		return nil
	}
	if _, is_declaration := init.derived.(^ast.Value_Decl); !is_declaration {
		return nil
	}
	return changes_of({init}).names
}
