package invert_if

import "../../request"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private)
plan_swap :: proc(ctx: ^request.Context, choice: Choice) -> (plan: Plan) {
	code := ctx.file.text
	body, is_read := body_of(code, choice.body)
	if !is_read {
		return {problem = "the 'if' is incomplete"}
	}
	header := header_of(ctx, choice, body)
	body_text := code[body.start:body.end]
	end := choice.statement.end.offset
	has_nothing := len(body.statements) == 0 && !body.is_do && is_blank(code[body.start + 1:body.end - 1])
	if choice.otherwise == nil && has_nothing {
		return {edit = {choice.start, end, strings.concatenate({header, body_text})}}
	}

	nl := newline_of(code)
	base := indentation(code, choice.start)
	unit := indent_unit(code, base, body)
	empty := strings.concatenate({"{", nl, base, "}"})
	before, after, new_body := " ", " ", empty
	if choice.otherwise != nil {
		keyword, is_found := keyword_in(code, body.end, choice.otherwise.pos.offset, .Else)
		if !is_found {
			return {problem = "the 'else' could not be read"}
		}
		start: int
		#partial switch _ in choice.otherwise.derived {
		case ^ast.If_Stmt, ^ast.When_Stmt:
			start = choice.otherwise.pos.offset
			chain := reindented(code, start, choice.otherwise.end.offset, base, strings.concatenate({base, unit}))
			new_body = fmt.aprintf("{{%s%s%s%s%s%s}}", nl, base, unit, chain, nl, base)
		case:
			other, is_block := body_of(code, choice.otherwise)
			if !is_block {
				return {problem = "the 'else' could not be read"}
			}
			start = other.start
			new_body = code[other.start:other.end]
		}
		before = code[body.end:keyword]
		after = code[keyword + len("else"):start]
	}
	new_else, is_chain := as_else_if(ctx, choice, body, base, unit)
	if !is_chain {
		new_else = body_text
	}
	result := strings.concatenate({header, new_body, before, "else", after, new_else})
	if new_else == empty {
		comments := strings.trim_space(strings.concatenate({before, after}))
		result = strings.concatenate({header, new_body}) if comments == "" else strings.concatenate({header, new_body, " ", comments})
	}
	return {edit = {choice.start, end, result}}
}

@(private = "file")
as_else_if :: proc(ctx: ^request.Context, choice: Choice, body: Body, base, unit: string) -> (text: string, ok: bool) {
	if body.is_do || body.is_inline || len(body.statements) != 1 {
		return
	}
	only := body.statements[0]
	#partial switch inner in only.derived {
	case ^ast.If_Stmt:
		if choice.is_when || inner.label != nil {
			return
		}
	case ^ast.When_Stmt:
		if !choice.is_when {
			return
		}
	case:
		return
	}
	code := ctx.file.text
	if only.state_flags != {} || !is_blank(code[body.start + 1:only.pos.offset]) || !is_blank(code[only.end.offset:body.end - 1]) {
		return
	}
	return reindented(code, only.pos.offset, only.end.offset, strings.concatenate({base, unit}), base), true
}
