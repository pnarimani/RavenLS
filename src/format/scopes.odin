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
	header_count:     i8,
	ternary_count:    i8,
	base_line:        i32,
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
}

@(private)
follow_token :: proc(state: ^State, index: int) {
	token := &state.tokens[index]
	scope := &state.scopes[len(state.scopes) - 1]
	line := i32(len(state.lines) - 1)
	was_at_start := scope.is_at_start
	if was_at_start {
		scope.is_at_start = false
		scope.element_line = line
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
		if state.tokens[index + 1].kind != .Import {
			push_header(scope, .Foreign, line)
		}
	case .For, .Switch, .Struct, .Union, .Enum, .Bit_Field, .Proc, .Asm:
		push_header(scope, token.kind, line)
	case .Case:
		scope.is_in_case_label = true
		scope.case_line = line
	case .Colon:
		if scope.is_in_case_label {
			scope.is_in_case_label = false
			start_element(scope)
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
		open_scope(state, index, scope, was_at_start)
	case .Close_Brace, .Close_Paren, .Close_Bracket:
		if len(state.scopes) > 1 {
			pop(&state.scopes)
		}
	}
}

@(private = "file")
open_scope :: proc(state: ^State, index: int, scope: ^Scope, is_statement: bool) {
	line := i32(len(state.lines) - 1)
	opened := Scope{is_at_start = true, base_line = line, element_line = line, case_line = -1}
	#partial switch state.tokens[index].kind {
	case .Open_Brace:
		header := last_header(scope)
		if header.kind == .Proc && state.previous.kind == .Proc {
			scope.header_count -= 1
			header = {}
		}
		#partial switch header.kind {
		case .Invalid:
			opened.kind = .Block if is_statement || starts_block(state, scope) else .Literal
		case .Struct, .Union, .Enum, .Bit_Field:
			opened.kind = .Fields
		case .Switch:
			opened.kind = .Switch
		case:
			opened.kind = .Block
		}
		if header.kind != .Invalid {
			opened.base_line = header.line
			scope.header_count = scope.header_count - 1 if opened.kind == .Fields || header.kind == .Proc else 0
		}
	case .Open_Paren:
		if last_header(scope).kind == .Proc && state.previous.kind != .Arrow_Right {
			opened.kind = .Parameters
		} else {
			opened.kind = .Arguments if is_operand_end(state.previous) else .Group
		}
	case .Open_Bracket:
		opened.kind = .Index
	}
	next := index + 1
	for state.tokens[next].kind == .Comment && state.tokens[next].line_breaks == 0 {
		next += 1
	}
	opened.hangs = opened.kind not_in OWN_LINES && state.tokens[next].line_breaks == 0
	append(&state.scopes, opened)
}

@(private = "file")
starts_block :: proc(state: ^State, scope: ^Scope) -> bool {
	if scope.kind not_in STATEMENTS {
		return false
	}
	#partial switch state.previous.kind {
	case .Colon, .Defer, .Do, .Comment:
		return true
	case .Ident:
		return state.before_previous.kind == .Hash
	}
	return false
}

@(private = "file")
is_clause_header :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .If, .When, .For, .Switch:
		return true
	}
	return false
}

@(private)
is_operand_end :: proc(token: Token) -> bool {
	#partial switch token.kind {
	case .Ident, .Integer, .Float, .Imag, .Rune, .String, .Close_Paren, .Close_Bracket, .Close_Brace, .Undef, .Question, .Context, .Typeid:
		return true
	}
	return false
}
