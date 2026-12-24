package invert_if

import "../../sema"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Exit :: struct {
	text:      string,
	copied:    ^ast.Stmt,
	otherwise: ^ast.Stmt,
	moved:     int,
}

@(private)
exit_of :: proc(source: ^Source, choice: Choice, around: Surroundings) -> (exit: Exit, ok: bool) {
	if around.block == nil && !around.is_else_if {
		return
	}
	body := body_of(source.file.text, choice.start, choice.body) or_return
	count := len(body.statements)
	if count == 0 {
		return
	}
	exit.moved = count
	if len(around.following) == 1 && is_jump(around.following[0]) {
		exit.copied = around.following[0]
		return exit, true
	}
	if len(around.following) > 0 {
		return
	}
	last := body.statements[count - 1]
	if falls_off(last, around) {
		exit.moved -= 1
	} else if count == 1 && is_jump(last) {
		return
	}
	switch {
	case around.tail == .Loop:
		exit.text = "continue"
	case around.tail == .Procedure && !has_results(around.procedure) && !is_diverging(around.procedure):
		exit.text = "return"
	case around.is_in_case:
		exit.text = "break"
	case:
		return
	}
	return exit, exit.moved > 0
}

@(private)
else_exit_of :: proc(source: ^Source, choice: Choice, around: Surroundings) -> (exit: Exit, ok: bool) {
	if around.block == nil && !around.is_else_if {
		return
	}
	other := choice.otherwise.derived.(^ast.Block_Stmt) or_return
	body := body_of(source.file.text, choice.start, choice.body) or_return
	leaving := statements_of(other.stmts)
	exit = {otherwise = choice.otherwise, moved = len(body.statements)}
	if exit.moved == 0 || len(leaving) == 0 || !never_continues(source, leaving[len(leaving) - 1]) {
		return
	}
	last := body.statements[exit.moved - 1]
	if len(around.following) == 0 && falls_off(last, around) {
		exit.moved -= 1
	} else if len(around.following) > 0 && !around.is_else_if && never_continues(source, last) {
		return
	}
	return exit, exit.moved > 0
}

@(private)
refusal_of :: proc(blocking: Blocking_Call, reason: string) -> string {
	if blocking.is_unknown {
		return fmt.aprintf("cannot tell what '%s' calls", blocking.name)
	}
	return reason
}

@(private)
deferred_in_condition :: proc(source: ^Source, choice: Choice) -> string {
	blocking, found := blocking_call_in(source, choice.statement, {choice.init, choice.condition})
	if !found {
		return ""
	}
	return refusal_of(blocking, fmt.aprintf("'%s' runs more code at the end of the 'if'", blocking.name))
}

@(private)
deferred_in_statements :: proc(source: ^Source, root: ^ast.Node, statements: []^ast.Stmt, has_defer: bool, reason: string) -> string {
	if has_defer {
		return reason
	}
	nodes := make([dynamic]^ast.Node, 0, len(statements))
	for statement in statements {
		append(&nodes, statement)
	}
	if blocking, found := blocking_call_in(source, root, nodes[:]); found {
		return refusal_of(blocking, reason)
	}
	return ""
}

@(private)
plan_exit :: proc(source: ^Source, choice: Choice, around: Surroundings, exit: Exit) -> (plan: Plan) {
	code := source.file.text
	body, _ := body_of(code, choice.start, choice.body)
	end := body.end
	other: Body
	if exit.otherwise != nil {
		is_read: bool
		if other, is_read = body_of(code, choice.start, exit.otherwise); !is_read {
			return {problem = "the 'else' could not be read"}
		}
		keyword, is_found := keyword_in(code, body.end, exit.otherwise.pos.offset, .Else)
		if !is_found || !is_blank(code[body.end:keyword]) || !is_blank(code[keyword + len("else"):other.start]) {
			return {problem = "there is a comment between the two branches"}
		}
		end = other.end
	}
	close_line := code[end:line_end_past_comments(code, end)]
	switch {
	case choice.label != nil:
		return {problem = "the 'if' has a label"}
	case choice.statement.state_flags != {}:
		return {problem = "the directive in front of the 'if' would no longer cover its body"}
	case !around.is_else_if && !starts_line(code, choice.start):
		return {problem = "the 'if' shares its line with other code"}
	case !body.is_tidy || exit.otherwise != nil && !other.is_tidy || !is_trivia(close_line):
		return {problem = "a brace of the 'if' shares its line with other code"}
	}
	if problem := deferred_in_condition(source, choice); problem != "" {
		return {problem = problem}
	}
	last := body.statements[len(body.statements) - 1]
	copies := exit.copied != nil && !never_continues(source, last)
	moves_exit := exit.copied != nil && !copies && !around.is_else_if
	hoisted: ^ast.Stmt
	if plan.problem = check_exit(source, choice, around, exit, body.statements[:exit.moved], copies, &hoisted); plan.problem != "" {
		return
	}
	if copies {
		if call, is_call := called_by(last); is_call && callee_symbol(source, call) == nil && callee_of(call) != nil {
			return {problem = fmt.aprintf("cannot tell what '%s' calls", callee_of(call).name)}
		}
	}

	nl := newline_of(code)
	base := indentation(code, choice.start)
	unit := indent_unit(code, base, body)
	outer := strings.concatenate({base, unit}) if around.is_else_if else base
	inner := strings.concatenate({outer, unit})
	is_allman := has_braces_on_their_own_lines(code, body)

	jump := exit.text
	jump_head := body.head
	is_segment := false
	switch {
	case exit.otherwise != nil:
		jump_head = other.head
		is_segment = !other.is_inline && (len(other.statements) > 1 || !is_blank(code[other.from:statement_start(code, other.statements[0])]))
		if is_segment {
			jump = reindented(code, other.from, other.to, indentation(code, statement_start(code, other.statements[0])), inner)
		} else {
			start := statement_start(code, other.statements[0]) if !other.is_inline else other.from
			jump = reindented(code, start, other.to, indentation(code, start), inner)
		}
	case moves_exit:
		from := next_line(code, body.end + len(close_line))
		copied_start, copied_end := statement_start(code, exit.copied), syntax.last_offset(exit.copied)
		to := line_end_past_comments(code, copied_end)
		if !is_trivia(code[line_start(code, copied_start):copied_start]) || !is_trivia(code[copied_end:to]) {
			return {problem = "the code after the 'if' shares its line with other code"}
		}
		from = after_blank_lines(code, from)
		jump = reindented(code, from, to, base, inner)
		is_segment = from < line_start(code, copied_start) || to != copied_end
		if !is_segment {
			jump = strings.trim_left_space(jump)
		}
		end = to
	case exit.copied != nil:
		start := statement_start(code, exit.copied)
		jump = reindented(code, start, syntax.last_offset(exit.copied), indentation(code, start), inner)
	}

	header := header_of(source, choice, body, hoisted != nil)
	b := strings.builder_make()
	start := choice.start
	if around.is_else_if {
		if keyword := strings.last_index(code[:choice.start], "else"); is_allman && keyword >= 0 && is_blank(code[keyword + len("else"):choice.start]) {
			start = keyword + len("else")
			fmt.sbprintf(&b, "%s%s", nl, base)
		}
		fmt.sbprintf(&b, "{{%s%s", nl, outer)
		first := next_line(header, 0)
		header = strings.concatenate({header[:first], reindented(header, first, len(header), base, outer)})
		last := strings.last_index_byte(header, '\n') + 1
		if last > 0 && header[last:] == base {
			header = strings.concatenate({header[:last], outer})
		}
	}
	if hoisted != nil {
		fmt.sbprintf(&b, "%s%s%s", syntax.source_of(source.file, hoisted), nl, outer)
	}
	strings.write_string(&b, header)
	is_one_line := body.is_inline && !is_segment && strings.index_byte(jump, '\n') < 0
	switch {
	case is_one_line && body.is_do:
		fmt.sbprintf(&b, "do %s", jump)
	case is_one_line:
		fmt.sbprintf(&b, "{{ %s }}", jump)
	case:
		fmt.sbprintf(&b, "{{%s%s", jump_head, nl)
		if !is_segment {
			strings.write_string(&b, inner)
		}
		fmt.sbprintf(&b, "%s%s%s}}", jump, nl, outer)
	}
	if !around.is_else_if {
		strings.write_string(&b, close_line)
		end = max(end, end_of_statements(code, choice, exit) + len(close_line))
	} else if exit.otherwise != nil {
		end = other.end
	} else {
		end = body.end
	}
	strings.write_string(&b, nl)
	if exit.otherwise != nil && comments_in(body.head) != "" {
		fmt.sbprintf(&b, "%s%s%s", outer, strings.trim_space(body.head), nl)
	}
	strings.write_string(&b, moved_body(code, body, exit.moved, strings.concatenate({base, unit}), outer, nl))
	if around.is_else_if {
		fmt.sbprintf(&b, "%s%s}}", nl, base)
	}
	return {edit = {start, end, strings.to_string(b)}}
}

@(private = "file")
end_of_statements :: proc(code: string, choice: Choice, exit: Exit) -> int {
	last := choice.body if exit.otherwise == nil else exit.otherwise
	body, _ := body_of(code, choice.start, last)
	return body.end
}

@(private = "file")
moved_body :: proc(code: string, body: Body, count: int, from, to, nl: string) -> string {
	end := body.to
	comment := ""
	if count < len(body.statements) {
		jump := body.statements[count]
		start := statement_start(code, jump)
		jump_end := syntax.last_offset(jump)
		comment = strings.trim_space(strings.trim_left(code[jump_end:max(jump_end, body.to)], " \t\r\n;"))
		if starts_line(code, start) && line_start(code, start) > body.from {
			end = end_of_line_before(code, start)
		} else {
			end = body.from + len(strings.trim_right(code[body.from:start], " \t;"))
		}
	}
	end = without_blank_lines_at_the_end(code, body.from, end)
	text := strings.concatenate({to, code[body.from:end]}) if body.is_inline else reindented(code, body.from, end, from, to)
	if comment == "" {
		return text
	}
	comment, _ = strings.replace_all(comment, strings.concatenate({"\n", from}), strings.concatenate({"\n", to}))
	return strings.concatenate({text, nl, to, comment})
}

@(private)
header_of :: proc(source: ^Source, choice: Choice, body: Body, without_init := false) -> string {
	code := source.file.text
	condition := choice.condition
	before := code[choice.start:choice.init.pos.offset if without_init else start_of(code, condition)]
	negated := negated_condition(source, condition)
	after := code[condition.end.offset:body.start]
	lead, trail: string
	if strings.trim_right_space(before) == before && !strings.has_prefix(negated, "(") {
		lead = " "
	}
	if after == "" && (lead != "" || !strings.has_suffix(negated, ")")) {
		trail = " "
	}
	return strings.concatenate({before, lead, negated, trail, after})
}

@(private = "file")
called_by :: proc(statement: ^ast.Stmt) -> (call: ^ast.Call_Expr, ok: bool) {
	expression := statement.derived.(^ast.Expr_Stmt) or_return
	return expression.expr.derived.(^ast.Call_Expr)
}

@(private = "file")
check_exit :: proc(source: ^Source, choice: Choice, around: Surroundings, exit: Exit, statements: []^ast.Stmt, copies: bool, hoisted: ^^ast.Stmt) -> string {
	moved := changes_of(statements)
	if moved.uses {
		return "the 'using' in the body would reach further"
	}
	declared := init_names(choice.init)
	in_body := mentioned_in(source, statements)
	in_exit: Mentions
	if exit.copied != nil {
		mention(source, &in_exit, exit.copied)
		if returned, is_return := exit.copied.derived.(^ast.Return_Stmt); is_return && len(returned.results) == 0 {
			for name in result_names(around.procedure) {
				in_exit[name] = 0
			}
		}
	}
	if exit.otherwise != nil {
		mention(source, &in_exit, exit.otherwise)
	}
	if exit.copied != nil {
		for node in around.chain {
			earlier := node.derived.(^ast.If_Stmt) or_continue
			for name in init_names(earlier.init) {
				if name.name in in_exit {
					return fmt.aprintf("the code after the 'if' uses '%s', which an earlier 'if' declares", name.name)
				}
			}
		}
	}
	is_needed := false
	for name in declared {
		if name.name in in_exit {
			if exit.otherwise == nil {
				return fmt.aprintf("the code after the 'if' uses '%s', which the 'if' declares", name.name)
			}
			is_needed = true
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
	later := in_exit
	if exit.otherwise != nil {
		is_followed = !around.is_else_if && (len(around.following) > 0 || around.is_in_when)
		later = nil if around.is_else_if else mentioned_in(source, around.following)
		for name in moved.names {
			if name.is_constant && name.name in in_exit {
				return fmt.aprintf("the 'else' would see the constant '%s' of the body", name.name)
			}
		}
	}
	if around.is_in_when {
		for statement in statements_after(choice.path, around.scope_at) {
			mention(source, &later, statement)
		}
	}
	if problem := check_names(source, choice, around, moved.names[:], later, is_followed || around.is_in_when); problem != "" {
		return problem
	}
	if !is_followed {
		return ""
	}
	if exit.otherwise != nil {
		if moved.sets_context {
			return "the 'context' the body sets would reach the code after the 'if'"
		}
		return deferred_in_statements(source, choice.statement, statements, moved.defers, "a 'defer' in the body would run after the code after the 'if'")
	}
	if moved.sets_context && reads_context(exit.copied) {
		return "the 'context' the body sets would reach the 'return'"
	}
	if reads_values(exit.copied, around.procedure) {
		return deferred_in_statements(source, choice.statement, statements, moved.defers, "a 'defer' in the body would run after the result of the 'return' is computed")
	}
	return ""
}

@(private)
check_names :: proc(source: ^Source, choice: Choice, around: Surroundings, moved: []Declared, later: Mentions, is_followed: bool, leaving: []^ast.Stmt = nil) -> string {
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
	if _, is_clause := choice.path[around.scope_at].derived.(^ast.Case_Clause); is_clause && at >= 3 {
		if switched, is_typed := choice.path[at - 3].derived.(^ast.Type_Switch_Stmt); is_typed && switched.tag != nil {
			if tag, is_tag := switched.tag.derived.(^ast.Assign_Stmt); is_tag {
				for name in tag.lhs {
					if ident, is_ident := name.derived.(^ast.Ident); is_ident {
						existing[ident.name] = true
					}
				}
			}
		}
	}
	parameters: []string
	if at >= 2 && around.procedure != nil && cast(^ast.Node)around.procedure == choice.path[at - 2] {
		for name in result_names(around.procedure) {
			existing[name] = true
		}
		parameters = parameter_names(around.procedure)
	}
	elsewhere: Mentions
	is_read := false
	for name in moved {
		if name.name in existing || !name.is_itself && slice.contains(parameters, name.name) {
			return fmt.aprintf("'%s' is already declared where the body would move to", name.name)
		}
		if has_using && (!source.is_built || sema.name_in_the_way(source.session, source.file, choice.start, name.name) != nil) {
			return fmt.aprintf("'%s' may already name something here", name.name)
		}
		if !name.is_constant {
			continue
		}
		if !is_read {
			elsewhere = mentioned_in(source, around.scope, choice.statement)
			mention(source, &elsewhere, choice.condition)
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
parameter_names :: proc(procedure: ^ast.Proc_Lit) -> []string {
	if procedure.type == nil || procedure.type.params == nil {
		return nil
	}
	return names_of_fields(procedure.type.params.list)
}

@(private = "file")
result_names :: proc(procedure: ^ast.Proc_Lit) -> []string {
	if !has_results(procedure) {
		return nil
	}
	return names_of_fields(procedure.type.results.list)
}

@(private = "file")
names_of_fields :: proc(fields: []^ast.Field) -> []string {
	names := make([dynamic]string)
	for field in fields {
		for name in field.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident {
				append(&names, ident.name)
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
