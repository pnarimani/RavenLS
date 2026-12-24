package format

import "core:odin/tokenizer"

@(private)
change_optional_tokens :: proc(state: ^State, index: int) {
	token := &state.tokens[index]
	scope := &state.scopes[len(state.scopes) - 1]
	#partial switch token.kind {
	case .Open_Brace:
		if !state.style.keeps_braces && token.line_breaks == 1 && opens_header_body(state, scope) && is_header_complete(state, scope) {
			join_line(state, index)
		}
	case .Else:
		if !state.style.keeps_braces && token.line_breaks == 1 && state.previous.kind == .Close_Brace && state.previous.starts_line && scope.kind in STATEMENTS {
			join_line(state, index)
		}
	case .Semicolon:
		if !state.style.keeps_semicolons && scope.kind in STATEMENTS && is_unneeded(state, index) {
			token.is_removed = true
		}
	case .Close_Brace, .Close_Paren:
		if (token.is_wrapped || !state.style.keeps_last_commas) && token.starts_line && takes_last_comma(scope) && !scope.is_at_start && state.previous.kind != .Semicolon && !state.tokens[state.previous_index].is_locked {
			state.tokens[state.previous_index].gets_comma = true
		}
	}
}

@(private = "file")
is_header_complete :: proc(state: ^State, scope: ^Scope) -> bool {
	last := i32(len(state.lines) - 1)
	return last_header(scope).line == last || is_closing(state.tokens[state.lines[last].first_token].kind)
}

@(private = "file")
join_line :: proc(state: ^State, index: int) {
	if state.tokens[index - 1].kind != .Comment {
		state.tokens[index].starts_line = false
	}
}

@(private = "file")
is_unneeded :: proc(state: ^State, index: int) -> bool {
	scope := &state.scopes[len(state.scopes) - 1]
	if state.tokens[index].starts_line || scope.is_at_start || is_clause_header(last_header(scope).kind) || !ends_statement_at_line_break(state.previous.kind) {
		return false
	}
	next := next_code_token(state.tokens, index)
	if next.kind == .Close_Brace {
		return true
	}
	ends_line := next.starts_line || next.kind == .EOF || state.tokens[index + 1].starts_line
	#partial switch next.kind {
	case .Open_Brace, .Else, .Where:
		return false
	}
	return ends_line
}

@(private)
takes_last_comma :: proc(scope: ^Scope) -> bool {
	#partial switch scope.kind {
	case .Arguments, .Parameters, .Literal, .Fields:
		return !scope.is_cast && !scope.is_assembly
	}
	return false
}

@(private = "file")
ends_statement_at_line_break :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Ident, .Context, .Typeid, .Break, .Continue, .Fallthrough, .Return, .Integer, .Float, .Imag, .Rune, .String, .Undef, .Question, .Pointer, .Close_Paren, .Close_Bracket, .Close_Brace, .Or_Return, .Or_Break, .Or_Continue:
		return true
	}
	return false
}
