package invert_if

import "../../syntax"
import "core:odin/ast"
import "core:strings"

@(private)
plan_swap :: proc(source: ^Source, choice: Choice) -> (plan: Plan) {
	code := source.file.text
	body, is_read := body_of(code, choice.start, choice.body)
	if !is_read {
		return {problem = "the 'if' is incomplete"}
	}
	keyword, is_found := keyword_in(code, body.end, choice.otherwise.pos.offset, .Else)
	if !is_found {
		return {problem = "the 'else' could not be read"}
	}
	nl := newline_of(code)
	base := indentation(code, choice.start)
	unit := indent_unit(code, base, body)
	start: int
	new_body: string
	moved: Body
	#partial switch _ in choice.otherwise.derived {
	case ^ast.If_Stmt, ^ast.When_Stmt:
		start = choice.otherwise.pos.offset
		chain := reindented(code, start, syntax.last_offset(choice.otherwise), base, strings.concatenate({base, unit}))
		new_body = strings.concatenate({"{", nl, base, unit, chain, nl, base, "}"})
	case:
		other, is_block := body_of(code, choice.start, choice.otherwise)
		if !is_block {
			return {problem = "the 'else' could not be read"}
		}
		start = other.start
		new_body = code[other.start:other.end]
		moved = other
	}
	before := code[body.end:keyword]
	if moved.is_do && (ends_in_open_branch(moved.statements[0]) || !separates_statements(before)) {
		new_body = in_braces(code, moved)
		before = " " if before == "" else before
	}
	after := code[keyword + len("else"):start]
	keeps_else := is_before_an_else(choice.path)
	new_else: string
	is_chain: bool
	if !keeps_else {
		new_else, is_chain = as_else_if(source, choice, body, base, unit)
	}
	if !is_chain {
		new_else = code[body.start:body.end]
	}
	if is_blank(after) {
		switch {
		case is_chain || body.is_do:
			after = " "
		case has_braces_on_their_own_lines(code, body):
			after = strings.concatenate({nl, base})
		}
	}
	header := header_of(source, choice, body)
	result := strings.concatenate({header, new_body, before, "else", after, new_else})
	if !keeps_else && len(body.statements) == 0 && !body.is_do && is_blank(code[body.start + 1:body.end - 1]) {
		comments := strings.trim_space(strings.concatenate({before, after}))
		result = strings.concatenate({header, new_body}) if comments == "" else strings.concatenate({header, new_body, " ", comments})
	}
	return {edit = {choice.start, syntax.last_offset(choice.statement), result}}
}

@(private = "file")
in_braces :: proc(code: string, body: Body) -> string {
	return strings.concatenate({"{ ", strings.trim_space(code[body.start + len("do"):body.end]), " }"})
}

@(private = "file")
as_else_if :: proc(source: ^Source, choice: Choice, body: Body, base, unit: string) -> (text: string, ok: bool) {
	if body.is_do || body.is_inline || len(body.statements) != 1 {
		return
	}
	only := body.statements[0]
	#partial switch inner in only.derived {
	case ^ast.If_Stmt:
		if choice.is_when {
			return
		}
	case ^ast.When_Stmt:
		if !choice.is_when {
			return
		}
	case:
		return
	}
	code := source.file.text
	end := syntax.last_offset(only)
	if !is_blank(code[body.start + 1:only.pos.offset]) || !is_blank(code[end:body.end - 1]) {
		return
	}
	return reindented(code, only.pos.offset, end, strings.concatenate({base, unit}), base), true
}
