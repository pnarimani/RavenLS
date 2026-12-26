package completion

import "../../sema"
import "../../trace"
import "../../syntax/parser"
import "core:slice"

@(private = "file")
LOOPED_BONUS :: 200

@(private = "file")
MAX_COUNT :: 1024

@(private = "file")
MAX_FIELD_DEPTH :: 2

@(private)
Allowed :: enum u8 {
	Anything,
	Nothing,
	In_Keyword,
	Do_Keyword,
	Literal_One,
	Source,
	Bound,
	Count,
}

@(private)
Restriction :: struct {
	allowed: Allowed,
	is_full: bool,
}

@(private = "file")
INTEGER_BUILTINS := []string{"len", "cap", "size_of", "align_of", "offset_of", "min", "max", "abs", "clamp", "card"}

@(private)
is_unroll_call :: proc(code: ^Code, opening: int) -> bool {
	return is_directive(code, opening - 1) && text_of(code, code.lexemes[opening - 1]) == "unroll"
}

@(private)
ends_unroll :: proc(code: ^Code, last: int) -> bool {
	if last < 0 {
		return false
	}
	lexeme := code.lexemes[last]
	if lexeme.kind == .Close_Paren {
		return lexeme.bracket == .Directive_Call && is_unroll_call(code, lexeme.partner)
	}
	return is_directive(code, last) && text_of(code, lexeme) == "unroll"
}

@(private)
is_unrolled_once :: proc(code: ^Code) -> bool {
	return is_unrolled_once_before(code, len(code.lexemes))
}

@(private = "file")
is_unrolled_once_before :: proc(code: ^Code, end: int) -> bool {
	last := end - 1
	return kind_at(code, last) == .Close_Paren && code.lexemes[last].partner == last - 2 && text_of(code, code.lexemes[last - 1]) == "1"
}

@(private)
restriction_of :: proc(c: ^Completer) -> Restriction {
	if opening, is_in_call := unroll_call_around(&c.code); is_in_call {
		return restriction_in_call(c, opening)
	}
	return restriction_in_header(c)
}

@(private = "file")
unroll_call_around :: proc(code: ^Code) -> (opening: int, found: bool) {
	#reverse for level in code.levels {
		#partial switch level.bracket {
		case .Group:
			continue
		case .Directive_Call:
			return level.opening, is_unroll_call(code, level.opening)
		}
		break
	}
	return
}

@(private = "file")
restriction_in_call :: proc(c: ^Completer, opening: int) -> Restriction {
	#partial switch c.slot {
	case .Operator:
		return {allowed = .Nothing}
	case .Unroll_Argument, .Unroll_Value:
		return {}
	}
	for i in opening + 1 ..< len(c.lexemes) {
		if text_of(c, c.lexemes[i]) == "tail" {
			return {}
		}
	}
	return {allowed = .Literal_One if is_before_a_loop_of_three_parts(c) else .Count}
}

@(private = "file")
restriction_in_header :: proc(c: ^Completer) -> Restriction {
	loop := unrolled_for_of(&c.code)
	if loop < 0 {
		return {}
	}
	#reverse for level in c.levels {
		if level.opening <= loop {
			break
		}
		if level.bracket != .Group {
			return {}
		}
	}
	is_full := kind_at(c, loop - 1) != .Close_Paren
	has_in := false
	for i in loop + 1 ..< len(c.lexemes) {
		has_in ||= c.lexemes[i].kind == .In
	}
	last := before_the_member(&c.code)
	if !has_in {
		if !is_full && is_unrolled_once_before(&c.code, loop) {
			return {}
		}
		#partial switch kind_at(c, last) {
		case .For, .Comma, .And:
			return {.Nothing, is_full}
		case .Ident:
			return {.In_Keyword, is_full}
		}
		return {}
	}
	#partial switch kind_at(c, last) {
	case .In:
		return {.Source, is_full}
	case .Range_Half, .Range_Full, .Add, .Sub, .Mul, .Quo, .Mod, .Mod_Mod, .And, .Or, .Xor, .Shl, .Shr, .And_Not:
		return {.Bound, is_full}
	}
	return {.Do_Keyword, is_full} if ends_operand(c, last) else {}
}

@(private = "file")
unrolled_for_of :: proc(code: ^Code) -> int {
	#reverse for lexeme, i in code.lexemes {
		#partial switch lexeme.kind {
		case .Semicolon:
			return -1
		case .Open_Brace, .Close_Brace:
			if lexeme.bracket == .Block {
				return -1
			}
		case .For:
			return i if ends_unroll(code, i - 1) else -1
		}
	}
	return -1
}

@(private = "file")
before_the_member :: proc(code: ^Code) -> int {
	last := len(code.lexemes) - 1
	for kind_at(code, last) == .Open_Paren && code.lexemes[last].bracket == .Group {
		last -= 1
	}
	for kind_at(code, last) == .Period {
		receiver := last - 1
		for kind_at(code, receiver) == .Close_Paren || kind_at(code, receiver) == .Close_Bracket {
			receiver = code.lexemes[receiver].partner - 1
		}
		if kind_at(code, receiver) == .Pointer {
			receiver -= 1
		}
		if kind_at(code, receiver) != .Ident {
			return last - 1
		}
		last = receiver - 1
	}
	return last
}

@(private)
admits :: proc(c: ^Completer, candidate: Candidate) -> bool {
	switch c.restriction.allowed {
	case .Anything:
		return true
	case .Nothing:
	case .In_Keyword:
		return candidate.symbol == nil && candidate.label == "in"
	case .Do_Keyword:
		return candidate.symbol == nil && candidate.label == "do"
	case .Literal_One:
		return candidate.label == "1"
	case .Source, .Bound, .Count:
		return candidate.symbol != nil && candidate.kind != .Method && leads_to_a_value(c, candidate.symbol)
	}
	return false
}

@(private = "file")
leads_to_a_value :: proc(c: ^Completer, symbol: ^sema.Symbol, is_imported := false) -> bool {
	type := sema.type_of(c.session, symbol)
	allowed := c.restriction.allowed
	if _, is_of_the_language := sema.attribute_of(symbol, "builtin"); is_of_the_language && (symbol.kind == .Procedure || symbol.kind == .Group) {
		return allowed != .Count && slice.contains(INTEGER_BUILTINS, symbol.name)
	}
	#partial switch symbol.kind {
	case .Import:
		if is_imported {
			return false
		}
		for member in sema.names_in_package(c.session, symbol.imported, context.temp_allocator) {
			if leads_to_a_value(c, member, true) {
				return true
			}
		}
	case .Type:
		base := sema.base_type(type)
		if allowed == .Source && base != nil {
			_, is_enum := base.variant.(sema.Enum)
			return is_enum
		}
	case .Constant:
		return is_count(symbol, type) if allowed == .Count else holds_a_value(c, type, true)
	case .Variable, .Parameter, .Field:
		return allowed != .Count && holds_a_value(c, type, false)
	case .Procedure:
		return allowed != .Count && returns_a_value(c, type)
	case .Group:
		if allowed != .Count {
			for member in sema.procedures_of(c.session, symbol, context.temp_allocator) {
				if returns_a_value(c, sema.type_of(c.session, member)) {
					return true
				}
			}
		}
	case .Builtin:
		return allowed != .Count && slice.contains(INTEGER_BUILTINS, symbol.name)
	}
	return false
}

@(private = "file")
is_integer :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic, is_basic := base.variant.(sema.Basic)
	return is_basic && (.Integer in basic.families || .Rune in basic.families)
}

@(private = "file")
is_count :: proc(symbol: ^sema.Symbol, type: ^sema.Type) -> bool {
	value, is_known := symbol.value.(i128)
	return is_known && value >= 1 && value <= MAX_COUNT && is_integer(type)
}

@(private = "file")
is_looped_over :: proc(c: ^Completer, type: ^sema.Type, is_constant: bool) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	is_grouped := !c.restriction.is_full
	#partial switch variant in base.variant {
	case sema.Array:
		return !variant.is_simd
	case sema.Enumerated_Array:
		return true
	case sema.Slice, sema.Dynamic_Array, sema.Fixed_Dynamic_Array:
		return is_grouped
	case sema.Soa:
		return is_grouped || variant.kind == .Fixed
	case sema.Basic:
		return !is_grouped && is_constant && .String in variant.families && variant.kind != .Cstring && variant.kind != .Cstring16
	}
	return false
}

@(private = "file")
holds_a_value :: proc(c: ^Completer, type: ^sema.Type, is_constant: bool, depth := 0) -> bool {
	if is_integer(type) && (is_constant || !c.restriction.is_full) {
		return true
	}
	if c.restriction.allowed == .Source && is_looped_over(c, type, is_constant) {
		return true
	}
	record := sema.base_type(type)
	if record == nil || depth == MAX_FIELD_DEPTH {
		return false
	}
	if pointer, is_pointer := record.variant.(sema.Pointer); is_pointer {
		record = sema.base_type(pointer.element)
	}
	if record == nil {
		return false
	}
	if _, is_struct := record.variant.(sema.Struct); !is_struct {
		return false
	}
	for member in sema.members_of(c.session, record, context.temp_allocator) {
		if member.method_name == "" && member.symbol.kind == .Field && holds_a_value(c, sema.type_of(c.session, member.symbol), is_constant, depth + 1) {
			return true
		}
	}
	return false
}

@(private = "file")
returns_a_value :: proc(c: ^Completer, type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	procedure, is_procedure_type := base.variant.(sema.Procedure)
	if !is_procedure_type || len(procedure.results) != 1 {
		return false
	}
	result := sema.type_of(c.session, procedure.results[0])
	if c.restriction.allowed == .Source && is_looped_over(c, result, false) {
		return true
	}
	return !c.restriction.is_full && is_integer(result)
}

@(private)
offer_unroll_counts :: proc(c: ^Completer) {
	trace.zone("completion: offer unroll counts")
	if c.restriction.allowed == .Literal_One {
		offer(c, {label = "1", kind = .Constant})
		return
	}
	find_visible_names(c)
	for visible in c.visible {
		symbol := visible.symbol
		if _, is_match := score_of(c, symbol.name); is_match {
			offer(c, {label = symbol.name, kind = kind_of(symbol), symbol = symbol})
		}
	}
}

@(private)
offer_unroll_tail :: proc(c: ^Completer) {
	trace.zone("completion: offer unroll tail")
	for i in innermost(c).opening + 1 ..< len(c.lexemes) {
		if text_of(c, c.lexemes[i]) == "tail" {
			return
		}
	}
	offer(c, {label = "tail", insert = named_value(c, "tail"), kind = .Field})
}

@(private)
offer_unroll_values :: proc(c: ^Completer) {
	trace.zone("completion: offer unroll values")
	if text_of(c, c.lexemes[len(c.lexemes) - 2]) != "tail" {
		return
	}
	c.expected = sema.unroll_tail_type(c.session)
	if c.expected == nil {
		return
	}
	offer_expected_values(c, c.start)
	find_visible_names(c)
	for visible in c.visible {
		symbol := visible.symbol
		if _, is_match := score_of(c, symbol.name); !is_match || symbol.kind != .Constant {
			continue
		}
		if sema.type_of(c.session, symbol) != nil && sema.agreement_of(c.session, symbol, c.expected) == .Same {
			offer(c, {label = symbol.name, kind = kind_of(symbol), symbol = symbol})
		}
	}
}

@(private = "file")
is_before_a_loop_of_three_parts :: proc(c: ^Completer) -> bool {
	rest := c.text[c.end:]
	scanner := parser.Tokenizer {
		flags = {.Insert_Semicolon},
	}
	parser.init_tokenizer(&scanner, rest, c.ctx.file.path, nil)
	token := parser.scan(&scanner)
	if token.kind != .Close_Paren {
		return false
	}
	if parser.scan(&scanner).kind != .For {
		return false
	}
	depth := 0
	for {
		token = parser.scan(&scanner)
		#partial switch token.kind {
		case .Open_Paren, .Open_Bracket:
			depth += 1
		case .Close_Paren, .Close_Bracket:
			depth -= 1
		case .Open_Brace:
			if depth <= 0 {
				return true
			}
		case .Semicolon:
			return token.text == ";"
		case .In:
			if depth <= 0 {
				return false
			}
		case .EOF:
			return false
		}
	}
}

@(private)
bonus_of_loop :: proc(c: ^Completer, visible: sema.Visible_Name) -> i32 {
	if c.restriction.allowed != .Source {
		return 0
	}
	symbol := visible.symbol
	#partial switch symbol.kind {
	case .Type:
		return LOOPED_BONUS if visible.origin != .Universe else 0
	case .Variable, .Parameter, .Constant:
		return LOOPED_BONUS if is_looped_over(c, symbol.type, symbol.kind == .Constant) else 0
	}
	return 0
}
