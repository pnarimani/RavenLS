package invert_if

import "../../request"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private)
Form :: enum {
	Common_End,
	Falls_Off,
	Returns_After,
}

@(private)
Guard :: struct {
	jump:  ^ast.Stmt,
	forms: bit_set[Form],
}

@(private)
guard_of :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings) -> (guard: Guard, ok: bool) {
	if around.block == nil {
		return
	}
	body := body_of(ctx.file.text, choice.body) or_return
	count := len(body.statements)
	following := around.following
	if count == 0 || !is_jump(body.statements[count - 1]) || len(following) == 0 || len(following) == 1 && is_jump(following[0]) {
		return
	}
	for statement in following {
		if branch, is_branch := statement.derived.(^ast.Branch_Stmt); is_branch && branch.tok.kind == .Fallthrough {
			return
		}
	}
	guard.jump = body.statements[count - 1]
	if source_of(ctx, guard.jump) == source_of(ctx, following[len(following) - 1]) {
		guard.forms += {.Common_End}
	}
	if never_continues(ctx, following[len(following) - 1]) {
		guard.forms += {.Returns_After}
	}
	#partial switch jump in guard.jump.derived {
	case ^ast.Branch_Stmt:
		is_here := jump.label == nil || jump.label.name == around.loop_label
		if jump.tok.kind == .Continue && around.tail == .Loop && is_here {
			guard.forms += {.Falls_Off}
		}
	case ^ast.Return_Stmt:
		switch {
		case around.tail != .Procedure:
		case has_results(around.procedure):
			guard.forms += {.Returns_After}
		case len(jump.results) == 0 && !is_diverging(around.procedure):
			guard.forms += {.Falls_Off}
		}
	}
	return guard, guard.forms != {}
}

@(private = "file")
Parts :: struct {
	code:                 string,
	nl, base, unit:       string,
	body:                 Body,
	close_line, header:   string,
	leading, jump_line:   string,
	has_leading_code:     bool,
}

@(private)
plan_wrap :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, guard: Guard) -> (plan: Plan) {
	code := ctx.file.text
	body, _ := body_of(code, choice.body)
	close_line := code[body.end:line_end(code, body.end)]
	switch {
	case choice.label != nil:
		return {problem = "the 'if' has a label"}
	case choice.statement.state_flags != {}:
		return {problem = "the directive in front of the 'if' would no longer cover the code"}
	case !starts_line(code, choice.start):
		return {problem = "the 'if' shares its line with other code"}
	case !body.is_tidy || !is_trivia(close_line):
		return {problem = "a brace of the 'if' shares its line with other code"}
	}
	if name, is_deferred := deferred_call_in(ctx, choice.statement, {choice.init, choice.condition}); is_deferred {
		return {problem = fmt.aprintf("'%s' runs more code at the end of the 'if'", name)}
	}
	first, last := statement_start(code, around.following[0]), around.following[len(around.following) - 1]
	if !starts_line(code, first) || line_start(code, first) == line_start(code, body.end) {
		return {problem = "the code after the 'if' shares its line with other code"}
	}
	to, is_clean := end_of_rest(code, around, last)
	if !is_clean {
		return {problem = "the code after the 'if' shares its line with a brace"}
	}

	parts := Parts {
		code       = code,
		nl         = newline_of(code),
		base       = indentation(code, choice.start),
		body       = body,
		close_line = close_line,
	}
	parts.unit = indent_unit(code, parts.base, body)
	parts.header = header_of(ctx, choice, body)
	split_body(ctx, &parts, guard.jump)

	declared := init_names(choice.init)
	later := mentioned_in(around.following)
	for name in declared {
		if use, is_used := later[name.name]; is_used && !is_declared_first(around.following, name.name, use) {
			return {problem = fmt.aprintf("the code after the 'if' uses another '%s' than the 'if' declares", name.name)}
		}
	}
	moved := changes_of(around.following)
	if problem := check_hoisting(around, choice, moved.names[:]); problem != "" {
		return {problem = problem}
	}

	from := next_line(code, body.end)
	problem := ""
	if .Common_End in guard.forms {
		if problem = check_common_end(ctx, choice, around, guard.jump, last, parts, declared[:]); problem == "" {
			return {edit = wrap_before(ctx, choice, &parts, from, last)}
		}
	}
	if .Falls_Off in guard.forms {
		return {edit = wrap_all(ctx, choice, around, &parts, from, to)}
	}
	if .Returns_After in guard.forms {
		return {edit = wrap_and_return(ctx, choice, around, &parts, guard, from, to, declared[:])}
	}
	return {problem = problem}
}

@(private = "file")
split_body :: proc(ctx: ^request.Context, parts: ^Parts, jump: ^ast.Stmt) {
	code := parts.code
	body := parts.body
	parts.has_leading_code = len(body.statements) > 1
	if body.is_inline {
		parts.leading = strings.trim_right(code[body.from:jump.pos.offset], " \t;")
		parts.jump_line = source_of(ctx, jump)
		return
	}
	jump_start := line_start(code, jump.pos.offset)
	if jump_start < body.from || !starts_line(code, jump.pos.offset) {
		parts.leading = strings.trim_right(code[body.from:jump.pos.offset], " \t;")
		parts.jump_line = source_of(ctx, jump)
		return
	}
	parts.leading = code[body.from:max(body.from, end_of_line_before(code, jump_start))]
	parts.jump_line = code[jump_start:body.to]
}

@(private = "file")
end_of_rest :: proc(code: string, around: Surroundings, last: ^ast.Stmt) -> (end: int, ok: bool) {
	last_end := syntax.last_offset(last)
	end = line_end(code, last_end)
	if !is_trivia(code[last_end:end]) {
		return
	}
	#partial switch block in around.block.derived {
	case ^ast.Block_Stmt:
		close := block.close.offset
		if close < end || !starts_line(code, close) {
			return
		}
		end = end_of_line_before(code, close)
		for is_blank(code[line_start(code, end):end]) {
			end = end_of_line_before(code, end)
		}
	case ^ast.Case_Clause:
		base := indentation(code, block.pos.offset)
		for offset := next_line(code, end); offset < len(code); offset = next_line(code, offset) {
			line := code[offset:line_end(code, offset)]
			if !strings.has_prefix(strings.trim_left_space(line), "//") || len(indentation(code, offset)) <= len(base) {
				break
			}
			end = line_end(code, offset)
		}
	}
	return end, true
}

@(private = "file")
is_declared_first :: proc(statements: []^ast.Stmt, name: string, first_use: int) -> bool {
	for declared in changes_of(statements).names {
		if declared.name == name {
			return declared.offset == first_use
		}
	}
	return false
}

@(private = "file")
check_hoisting :: proc(around: Surroundings, choice: Choice, moved: []Declared) -> string {
	elsewhere: Mentions
	is_read := false
	for name in moved {
		if !name.is_constant {
			continue
		}
		if !is_read {
			for statement in around.statements {
				if statement.pos.offset < around.following[0].pos.offset {
					mention(&elsewhere, statement)
				}
			}
			is_read = true
		}
		if name.name in elsewhere {
			return fmt.aprintf("code before would no longer see the constant '%s'", name.name)
		}
	}
	return ""
}

@(private = "file")
check_common_end :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, jump, last: ^ast.Stmt, parts: Parts, declared: []Declared) -> string {
	rest := around.following[:len(around.following) - 1]
	if !starts_line(parts.code, last.pos.offset) {
		return "the code after the 'if' shares its line with other code"
	}
	used: Mentions
	mention(&used, jump)
	inner := changes_of(rest)
	body := changes_of(parts.body.statements)
	for name in inner.names {
		if name.name in used {
			return fmt.aprintf("the '%s' of the last line would be another one", name.name)
		}
	}
	for name in body.names {
		if name.name in used {
			return fmt.aprintf("the '%s' of the last line would be another one", name.name)
		}
	}
	for name in declared {
		if name.name in used {
			return fmt.aprintf("the '%s' of the last line would be another one", name.name)
		}
	}
	if (inner.sets_context || body.sets_context) && reads_context(jump) {
		return "the 'context' set before the last line would no longer reach it"
	}
	if reads_values(jump, around.procedure) && (inner.defers || body.defers || has_deferred_statement(ctx, around.block, rest) || has_deferred_statement(ctx, choice.statement, parts.body.statements)) {
		return "a 'defer' would run before the result of the 'return' is computed"
	}
	return ""
}

@(private = "file")
wrap_before :: proc(ctx: ^request.Context, choice: Choice, parts: ^Parts, from: int, last: ^ast.Stmt) -> Edit {
	code := parts.code
	to := end_of_line_before(code, last.pos.offset)
	for is_blank(code[line_start(code, to):to]) {
		to = end_of_line_before(code, to)
	}
	b := strings.builder_make()
	write_comments_above(&b, parts)
	write_wrapped(&b, parts, reindented(code, from, to, parts.base, strings.concatenate({parts.base, parts.unit})), !parts.has_leading_code)
	if parts.has_leading_code {
		write_else(&b, parts, parts.leading)
	}
	strings.write_string(&b, parts.close_line)
	return {choice.start, to, strings.to_string(b)}
}

@(private = "file")
wrap_all :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, parts: ^Parts, from, to: int) -> Edit {
	code := parts.code
	body := parts.body
	only := around.following[0]
	only_start, only_end := statement_start(code, only), syntax.last_offset(only)
	is_single := len(around.following) == 1 && line_start(code, from) == line_start(code, only_start) && to == only_end
	if body.is_inline && is_single && !parts.has_leading_code && is_blank(parts.close_line) && strings.index_byte(code[only_start:only_end], '\n') < 0 {
		statement := code[only_start:only_end]
		text := fmt.aprintf("%sdo %s", parts.header, statement) if body.is_do else fmt.aprintf("%s{{ %s }}", parts.header, statement)
		return {choice.start, to, text}
	}
	b := strings.builder_make()
	write_comments_above(&b, parts)
	write_wrapped(&b, parts, reindented(code, from, to, parts.base, strings.concatenate({parts.base, parts.unit})), !parts.has_leading_code)
	if parts.has_leading_code {
		jump_comment := comment_of_jump(parts)
		leading := parts.leading if jump_comment == "" else strings.concatenate({parts.leading, parts.nl, parts.base, parts.unit, jump_comment})
		write_else(&b, parts, leading)
	}
	strings.write_string(&b, parts.close_line)
	return collapsed_else(ctx, choice, parts, {choice.start, to, strings.to_string(b)})
}

@(private = "file")
wrap_and_return :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, parts: ^Parts, guard: Guard, from, to: int, declared: []Declared) -> Edit {
	code := parts.code
	inner := strings.concatenate({parts.base, parts.unit})
	b := strings.builder_make()
	has_else := needs_else(ctx, choice, around, parts, declared)
	write_wrapped(&b, parts, reindented(code, from, to, parts.base, inner), !has_else && !parts.has_leading_code)
	if has_else {
		write_else(&b, parts, code[parts.body.from:parts.body.to])
		strings.write_string(&b, parts.close_line)
	} else {
		strings.write_string(&b, parts.close_line)
		strings.write_string(&b, parts.nl)
		if parts.body.is_inline {
			if parts.has_leading_code {
				fmt.sbprintf(&b, "%s%s%s", parts.base, parts.leading, parts.nl)
			}
			fmt.sbprintf(&b, "%s%s", parts.base, parts.jump_line)
		} else {
			if comment := strings.trim_space(parts.body.head); comment != "" && parts.has_leading_code {
				fmt.sbprintf(&b, "%s%s%s", parts.base, comment, parts.nl)
			}
			strings.write_string(&b, reindented(code, parts.body.from, parts.body.to, inner, parts.base))
		}
	}
	return {choice.start, to, strings.to_string(b)}
}

@(private = "file")
needs_else :: proc(ctx: ^request.Context, choice: Choice, around: Surroundings, parts: ^Parts, declared: []Declared) -> bool {
	body := changes_of(parts.body.statements)
	if body.uses {
		return true
	}
	used := mentioned_in(parts.body.statements)
	for name in declared {
		if name.name in used {
			return true
		}
	}
	leaving := make([dynamic]^ast.Stmt, 0, len(around.following) + 1)
	append(&leaving, choice.statement)
	append(&leaving, ..around.following)
	return check_names(ctx, choice, around, body.names[:], {}, false, leaving[:]) != ""
}

@(private = "file")
write_wrapped :: proc(b: ^strings.Builder, parts: ^Parts, rest: string, keeps_head: bool) {
	head := parts.body.head if keeps_head && !parts.body.is_inline else ""
	fmt.sbprintf(b, "%s{{%s%s%s%s%s}}", parts.header, head, parts.nl, rest, parts.nl, parts.base)
}

@(private = "file")
write_else :: proc(b: ^strings.Builder, parts: ^Parts, content: string) {
	strings.write_string(b, " else {")
	if !parts.body.is_inline {
		strings.write_string(b, parts.body.head)
	}
	strings.write_string(b, parts.nl)
	if parts.body.is_inline || !starts_with_space(content) && !is_blank(content) {
		strings.write_string(b, parts.base)
		strings.write_string(b, parts.unit)
	}
	fmt.sbprintf(b, "%s%s%s}}", content, parts.nl, parts.base)
}

@(private = "file")
starts_with_space :: proc(content: string) -> bool {
	return len(content) > 0 && (content[0] == ' ' || content[0] == '\t')
}

@(private = "file")
comment_of_jump :: proc(parts: ^Parts) -> string {
	at := strings.index(parts.jump_line, "//")
	block := strings.index(parts.jump_line, "/*")
	if block >= 0 && (at < 0 || block < at) {
		at = block
	}
	return parts.jump_line[at:] if at >= 0 else ""
}

@(private = "file")
write_comments_above :: proc(b: ^strings.Builder, parts: ^Parts) {
	if parts.has_leading_code {
		return
	}
	inner := strings.concatenate({parts.base, parts.unit})
	if !parts.body.is_inline && !is_blank(parts.leading) {
		comments := reindented(parts.code, parts.body.from, parts.body.from + len(parts.leading), inner, parts.base)
		fmt.sbprintf(b, "%s%s%s", strings.trim_left(comments, " \t\r\n"), parts.nl, parts.base)
	}
	if comment := comment_of_jump(parts); comment != "" {
		fmt.sbprintf(b, "%s%s%s", comment, parts.nl, parts.base)
	}
}

@(private = "file")
collapsed_else :: proc(ctx: ^request.Context, choice: Choice, parts: ^Parts, edit: Edit) -> Edit {
	at := len(choice.path) - 1
	if at < 2 {
		return edit
	}
	block, is_block := choice.path[at - 1].derived.(^ast.Block_Stmt)
	outer, is_if := choice.path[at - 2].derived.(^ast.If_Stmt)
	if !is_block || !is_if || cast(^ast.Node)outer.else_stmt != choice.path[at - 1] {
		return edit
	}
	code := parts.code
	open, close := block.open.offset, block.close.offset
	if !is_blank(code[open + 1:edit.start]) || !is_blank(code[edit.end:close]) || block.state_flags != {} || block.label != nil {
		return edit
	}
	around_indentation := indentation(code, open)
	text := reindented(edit.text, 0, len(edit.text), parts.base, around_indentation)
	if !strings.has_prefix(text, "if ") {
		return edit
	}
	return {open, close + 1, text}
}
