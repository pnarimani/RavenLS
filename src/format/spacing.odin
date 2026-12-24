package format

import "core:odin/tokenizer"

@(private)
Space :: enum u8 {
	None,
	One,
	As_Written,
}

@(private)
Role :: enum u8 {
	Plain,
	Prefix,
	Postfix,
	Pointer_After_Bracket,
	Spaced_Operator,
	Dense_Operator,
	Directive,
	Cast_End,
	Parameters_End,
	Result_Arrow,
	Diverging,
	Selector_Arrow,
	Padded_Opener,
	Dense_Opener,
}

@(private)
role_of :: proc(state: ^State, index: int) -> Role {
	token := state.tokens[index]
	previous := state.previous
	scope := &state.scopes[len(state.scopes) - 1]
	follows_operand := is_operand_end(previous) || previous.role == .Directive && token.kind != .Pointer
	follows_operand &&= !scope.is_at_start
	#partial switch token.kind {
	case .Not:
		return .Diverging if previous.role == .Result_Arrow else .Prefix
	case .Pointer:
		if !follows_operand {
			return .Prefix
		}
		return .Pointer_After_Bracket if previous.kind == .Close_Bracket || previous.kind == .Close_Paren else .Postfix
	case .Sub, .Add, .And, .Xor, .Mul_Mul, .Ellipsis:
		return operator_role(state, index) if follows_operand else .Prefix
	case .Mul, .Quo, .Mod, .Mod_Mod, .Or, .And_Not, .Shl, .Shr, .Range_Half, .Range_Full:
		return operator_role(state, index)
	case .Eq:
		if previous.kind != .Colon && scope.kind not_in STATEMENTS && scope.kind not_in (bit_set[Scope_Kind]{.Fields, .Parameters}) {
			return operator_role(state, index)
		}
		return .Spaced_Operator
	case .Colon:
		if scope.kind != .Index {
			return .Plain
		}
		is_open_ended := previous.kind == .Open_Bracket || state.tokens[index + 1].kind == .Close_Bracket
		return .Dense_Operator if is_open_ended else operator_role(state, index)
	case .Question:
		return .Plain if previous.kind == .Period || previous.kind == .Open_Bracket else .Spaced_Operator
	case .Ident:
		return .Directive if previous.kind == .Hash else .Plain
	case .Arrow_Right:
		return .Selector_Arrow if follows_operand && previous.role != .Parameters_End else .Result_Arrow
	case .Close_Paren:
		if scope.is_cast {
			return .Cast_End
		}
		return .Parameters_End if scope.kind == .Parameters else .Plain
	case .Close_Brace, .Close_Bracket:
		return .Plain
	}
	return .Plain
}

@(private = "file")
operator_role :: proc(state: ^State, index: int) -> Role {
	token := state.tokens[index]
	next := state.tokens[index + 1]
	is_dense := next.start == token.end && (index == 0 || token.start == state.tokens[index - 1].end)
	return .Dense_Operator if is_dense else .Spaced_Operator
}

@(private)
space_before :: proc(state: ^State, index: int) -> Space {
	token := state.tokens[index]
	before := state.tokens[index - 1]
	scope := &state.scopes[len(state.scopes) - 1]
	if scope.is_assembly || token.is_gap_verbatim {
		return .As_Written
	}
	if token.kind == .Comment || before.kind == .Comment {
		is_line_comment := token.kind == .Comment && state.code[token.start + 1] == '/'
		return .One if is_line_comment && token.start == before.end else .As_Written
	}
	space := wanted_space(state, scope, token, before)
	if space == .None && token.start > before.end && would_merge(state.code[before.end - 1], state.code[token.start]) {
		return .One
	}
	return space
}

@(private = "file")
wanted_space :: proc(state: ^State, scope: ^Scope, token, before: Token) -> Space {
	#partial switch token.role {
	case .Dense_Operator, .Selector_Arrow:
		return .None
	case .Spaced_Operator:
		return .None if before.kind == .Colon else .One
	case .Postfix:
		return .None
	case .Pointer_After_Bracket:
		return .As_Written if before.role == .Cast_End else .None
	case .Result_Arrow:
		return .One
	}

	follows_operand := is_operand_end(before)
	#partial switch token.kind {
	case .Comma, .Close_Paren, .Close_Bracket:
		return .None
	case .Semicolon:
		return .None if follows_operand else .As_Written
	case .Close_Brace:
		if before.kind == .Open_Brace {
			return .None
		}
		return .One if scope.is_padded else .None
	case .Period:
		if follows_operand {
			return .As_Written if before.role == .Cast_End else .None
		}
	case .Question:
		return .None
	case .Colon:
		return space_before_colon(state, scope, token, before)
	case .Open_Paren:
		if before.role == .Cast_End {
			return .As_Written
		}
		if before.kind == .String && state.before_previous.kind == .Proc {
			return .One
		}
		if follows_operand || before.role == .Directive || is_followed_by_parenthesis(before.kind) {
			return .None
		}
	case .Open_Bracket:
		if last_header(scope).kind == .Asm {
			return .One
		}
		if before.role == .Cast_End || before.role == .Directive {
			return .None if is_layout_directive(state, before) else .As_Written
		}
		if follows_operand || is_followed_by_bracket(before.kind) {
			return .None
		}
	case .Open_Brace:
		if opens_header_body(state, scope) {
			is_empty := state.tokens[state.current + 1].kind == .Close_Brace
			return .As_Written if before.kind == .Proc || before.kind == .Struct && is_empty else .One
		}
		if follows_operand && !starts_block(state, scope) {
			return .As_Written
		}
	case .Dollar, .Hash:
		if before.kind == .Close_Bracket {
			return .None
		}
	}

	if before.role == .Cast_End {
		return .As_Written
	}
	#partial switch before.role {
	case .Prefix, .Dense_Operator, .Selector_Arrow, .Dense_Opener:
		return .None
	case .Padded_Opener:
		return .One
	case .Pointer_After_Bracket:
		return .None if starts_type(token.kind) else .One
	}
	#partial switch before.kind {
	case .Open_Paren, .Open_Bracket, .Period, .Dollar, .At, .Hash:
		return .None
	case .Close_Bracket:
		return .None if starts_type(token.kind) else .One
	case .Comma:
		return .As_Written if token.kind == .Period && scope.kind == .Literal else .One
	}
	return .One
}

@(private = "file")
space_before_colon :: proc(state: ^State, scope: ^Scope, token, before: Token) -> Space {
	if before.kind == .Colon || scope.is_in_case_label {
		return .None
	}
	if scope.question_count > 0 || scope.colon_count > 0 {
		return .One
	}
	next := state.tokens[state.current + 1]
	if next.kind == .Colon || next.kind == .Eq {
		return .One
	}
	if scope.kind in STATEMENTS {
		for following in state.tokens[state.current + 1:] {
			if following.starts_line || following.kind == .Eq || following.kind == .EOF {
				break
			}
			if following.kind == .Colon {
				return .As_Written
			}
		}
	}
	return .None
}

@(private = "file")
is_layout_directive :: proc(state: ^State, token: Token) -> bool {
	name := state.code[token.start:token.end]
	return name == "soa" || name == "simd"
}

@(private = "file")
is_followed_by_parenthesis :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Proc, .Struct, .Union, .Cast, .Transmute, .Asm, .Pointer:
		return true
	}
	return false
}

@(private = "file")
is_followed_by_bracket :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Map, .Bit_Set, .Matrix, .Dynamic:
		return true
	}
	return false
}

@(private = "file")
starts_type :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Ident, .Open_Bracket, .Open_Paren, .Dollar, .Hash, .Pointer, .Struct, .Union, .Enum, .Bit_Field, .Bit_Set, .Map, .Matrix, .Proc, .Distinct, .Typeid, .Dynamic:
		return true
	}
	return false
}

@(private = "file")
would_merge :: proc(left, right: byte) -> bool {
	is_word :: proc(character: byte) -> bool {
		switch character {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
			return true
		}
		return false
	}
	is_operator :: proc(character: byte) -> bool {
		switch character {
		case '+', '-', '*', '/', '%', '&', '|', '~', '<', '>', '=', '!', '.':
			return true
		}
		return false
	}
	return is_word(left) && is_word(right) || is_operator(left) && is_operator(right) || left == '.' && is_word(right) && right <= '9'
}
