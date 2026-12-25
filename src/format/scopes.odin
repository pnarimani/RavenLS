package format

import "core:odin/tokenizer"

@(private)
Scope_Kind :: enum u8 {
	File,
	Block,
	Switch,
	Fields,
	Literal,
	Arguments,
	Parameters,
	Group,
	Index,
}

@(private)
STATEMENTS :: bit_set[Scope_Kind]{.File, .Block, .Switch}

@(private)
OWN_LINES :: STATEMENTS + {.Fields}

@(private)
Header :: struct {
	kind: tokenizer.Token_Kind,
	line: i32,
}

MAX_HEADERS :: 4

@(private)
Scope :: struct {
	kind:             Scope_Kind,
	is_at_start:      bool,
	is_in_case_label: bool,
	hangs:            bool,
	is_cast:          bool,
	is_assembly:      bool,
	is_padded:        bool,
	control_flow:     tokenizer.Token_Kind,
	question_count:   i8,
	colon_count:      i8,
	header_count:     i8,
	ternary_count:    i8,
	base_line:        i32,
	first_token:      i32,
	element_line:     i32,
	case_line:        i32,
	headers:          [MAX_HEADERS]Header,
}

@(private)
push_header :: proc(scope: ^Scope, kind: tokenizer.Token_Kind, line: i32) {
	if scope.header_count < MAX_HEADERS {
		scope.headers[scope.header_count] = {kind, line}
		scope.header_count += 1
	}
}

@(private)
last_header :: proc(scope: ^Scope) -> Header {
	return scope.headers[scope.header_count - 1] if scope.header_count > 0 else {}
}

@(private)
start_element :: proc(scope: ^Scope) {
	scope.is_at_start = true
	scope.header_count = 0
	scope.ternary_count = 0
	scope.question_count = 0
	scope.colon_count = 0
}

@(private)
follow_token :: proc(state: ^State, index: int) {
	token := &state.tokens[index]
	scope := &state.scopes[len(state.scopes) - 1]
	line := i32(len(state.lines) - 1)
	was_at_start := scope.is_at_start
	starts_statement := was_at_start && scope.kind in STATEMENTS
	if was_at_start {
		scope.is_at_start = false
		scope.element_line = line
	}
	if starts_statement && state.style.blank_lines_after_control_flow > 0 {
		separate_from_control_flow(state, index, scope)
	}

	#partial switch token.kind {
	case .If, .When:
		if is_operand_end(state.previous) && !was_at_start {
			scope.ternary_count += 1
		} else {
			push_header(scope, token.kind, line)
		}
	case .Else:
		if scope.ternary_count > 0 {
			scope.ternary_count -= 1
		} else {
			push_header(scope, .Else, line)
		}
	case .Foreign:
		push_header(scope, .Import if state.tokens[index + 1].kind == .Import else .Foreign, line)
	case .For, .Switch, .Struct, .Union, .Enum, .Bit_Field, .Proc, .Asm:
		push_header(scope, token.kind, line)
	case .Do:
		scope.header_count = 0
	case .Case:
		scope.is_in_case_label = true
		scope.case_line = line
	case .Colon:
		if scope.question_count > 0 {
			scope.question_count -= 1
		} else if scope.is_in_case_label {
			scope.is_in_case_label = false
			start_element(scope)
		} else {
			scope.colon_count = min(scope.colon_count + 1, 2)
		}
	case .Question:
		if state.previous.kind != .Period && state.previous.kind != .Open_Bracket {
			scope.question_count += 1
		}
	case .Comma:
		if scope.kind not_in STATEMENTS {
			start_element(scope)
		}
	case .Semicolon:
		if scope.kind in OWN_LINES && !is_clause_header(last_header(scope).kind) {
			start_element(scope)
		}
	case .Open_Brace, .Open_Paren, .Open_Bracket:
		open_scope(state, index, scope, starts_statement)
	case .Close_Brace, .Close_Paren, .Close_Bracket:
		if len(state.scopes) > 1 {
			pop(&state.scopes)
		}
	}
}

@(private = "file")
separate_from_control_flow :: proc(state: ^State, index: int, scope: ^Scope) {
	#partial switch state.tokens[index].kind {
	case .Semicolon:
		return
	case .Else, .Where, .Close_Brace, .Close_Paren, .Close_Bracket:
		scope.control_flow = .Invalid
		return
	}
	before := scope.control_flow
	scope.control_flow = control_flow_of(state.tokens, index)
	if before == .Invalid || before == .Defer && scope.control_flow == .Defer || state.tokens[index].kind == .Case {
		return
	}
	first := index
	for state.tokens[first - 1].kind == .Comment && state.tokens[first - 1].starts_line {
		first -= 1
	}
	if !state.tokens[first].starts_line {
		return
	}
	for token in state.tokens[first:index + 1] {
		if token.line_breaks > 1 {
			return
		}
	}
	state.tokens[first].needs_blank_line = true
}

@(private = "file")
control_flow_of :: proc(tokens: []Token, start: int) -> tokenizer.Token_Kind {
	index := start
	for {
		#partial switch tokens[index].kind {
		case .If, .When, .For, .Switch, .Defer:
			return tokens[index].kind
		case .Ident:
			if tokens[index + 1].kind != .Colon {
				return .Invalid
			}
			index += 2
		case .Hash:
			index += 2
		case:
			return .Invalid
		}
		if tokens[index - 1].ends_statement {
			return .Invalid
		}
	}
}

@(private = "file")
open_scope :: proc(state: ^State, index: int, scope: ^Scope, is_statement: bool) {
	line := i32(len(state.lines) - 1)
	opened := Scope{is_at_start = true, base_line = line, element_line = line, case_line = -1, is_assembly = scope.is_assembly}
	#partial switch state.tokens[index].kind {
	case .Open_Brace:
		header: Header
		if opens_header_body(state, scope) {
			header = last_header(scope)
		}
		if header.kind == .Proc && state.previous.kind == .Proc {
			scope.header_count -= 1
			header = {}
		}
		#partial switch header.kind {
		case .Invalid:
			opened.kind = .Block if is_statement || starts_block(state, scope) else .Literal
		case .Struct, .Union, .Enum, .Bit_Field:
			opened.kind = .Fields
		case .Import:
			opened.kind = .Literal
		case .Switch:
			opened.kind = .Switch
		case .Asm:
			opened.kind = .Block
			opened.is_assembly = true
		case:
			opened.kind = .Block
		}
		if header.kind != .Invalid {
			opened.base_line = header.line
			scope.header_count = scope.header_count - 1 if opened.kind == .Fields || header.kind == .Proc else 0
		}
	case .Open_Paren:
		if (last_header(scope).kind == .Proc || last_header(scope).kind == .Asm) && state.previous.kind != .Arrow_Right {
			opened.kind = .Parameters
		} else {
			opened.kind = .Arguments if is_operand_end(state.previous) else .Group
		}
		opened.is_cast = state.previous.kind == .Cast || state.previous.kind == .Transmute
	case .Open_Bracket:
		opened.kind = .Index
		opened.is_assembly ||= last_header(scope).kind == .Asm
	}
	next := index + 1
	if state.tokens[index].kind == .Open_Brace {
		opened.is_padded = opened.kind in STATEMENTS || is_written_padded(state, index)
		state.tokens[index].role = .Padded_Opener if opened.is_padded else .Dense_Opener
	}
	for state.tokens[next].kind == .Comment && !state.tokens[next].starts_line {
		next += 1
	}
	opened.first_token = i32(index + 1)
	opened.hangs = opened.kind not_in OWN_LINES && !state.tokens[next].starts_line
	state.tokens[index].opens_list = takes_last_comma(&opened)
	append(&state.scopes, opened)
}

@(private = "file")
is_written_padded :: proc(state: ^State, opener: int) -> bool {
	first := state.tokens[opener + 1]
	if first.starts_line || first.start == state.tokens[opener].end {
		return false
	}
	depth := 0
	for token, i in state.tokens[opener:] {
		if i > 0 && token.starts_line || token.kind == .EOF {
			break
		}
		#partial switch token.kind {
		case .Open_Brace:
			depth += 1
		case .Close_Brace:
			depth -= 1
			if depth == 0 {
				return token.start > state.tokens[opener + i - 1].end
			}
		}
	}
	return true
}

@(private)
opens_header_body :: proc(state: ^State, scope: ^Scope) -> bool {
	if scope.header_count == 0 {
		return false
	}
	if state.previous.kind == .Semicolon {
		return true
	}
	#partial switch state.previous.kind {
	case .B_Operator_Begin ..= .B_Operator_End, .In, .Not_In, .Or_Else:
		return is_operand_end(state.previous) || state.previous.kind == .Pointer
	}
	return true
}

@(private)
starts_block :: proc(state: ^State, scope: ^Scope) -> bool {
	if scope.kind not_in STATEMENTS {
		return false
	}
	#partial switch state.previous.kind {
	case .Colon:
		return scope.colon_count == 1
	case .Defer, .Do:
		return true
	case .Ident:
		return state.before_previous.kind == .Hash
	}
	return false
}

@(private)
is_clause_header :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .If, .When, .For, .Switch:
		return true
	}
	return false
}

@(private)
is_operand_end :: proc(token: Token) -> bool {
	#partial switch token.role {
	case .Directive, .Cast_End, .Spaced_Operator, .Dense_Operator:
		return false
	case .Postfix, .Pointer_After_Bracket, .Diverging:
		return true
	}
	#partial switch token.kind {
	case .Ident, .Integer, .Float, .Imag, .Rune, .String, .Close_Paren, .Close_Bracket, .Close_Brace, .Undef, .Question, .Context, .Typeid, .Or_Return, .Or_Break, .Or_Continue:
		return true
	}
	return false
}
