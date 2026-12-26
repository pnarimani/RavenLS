package completion

import "../../syntax"
import "../../trace"
import "core:odin/tokenizer"
import "core:strings"

@(private)
Slot :: enum u8 {
	None,
	Top_Level,
	Statement,
	Else,
	Expression,
	Definition,
	Type,
	Operator,
	Literal,
	Argument,
	Case,
	Procedure_Name,
	Struct_Field,
	Parameter,
	Foreign,
	Break,
	Continue,
	Member,
	Method,
	Selector,
	Directive,
	Attribute,
	Text,
	Unrolled_Loop,
	Unroll_Count,
	Unroll_Argument,
	Unroll_Value,
}

@(private)
Place :: struct {
	using code: Code,
	slot:       Slot,
	prefix:     string,
}

@(private)
find_place :: proc(file: ^syntax.File, cursor: int) -> (place: Place) {
	trace.zone("completion: find place")
	defer trace.note("completion: lexemes", len(place.lexemes))
	place.code = read_code(file, cursor)
	place.prefix = file.text[place.start:cursor]
	if is_in_file_tag(&place.code, cursor) {
		place.surrounding = .Text
	}
	switch place.surrounding {
	case .Nothing:
	case .Text:
		place.slot = .Text
		take_word(&place, cursor)
	case .Code:
		forget_a_dot_in_another_line(&place.code)
		place.slot = slot_after(&place.code, len(place.lexemes) - 1)
	}
	return
}

@(private = "file")
is_in_file_tag :: proc(code: ^Code, cursor: int) -> bool {
	last := len(code.lexemes) - 1
	return kind_at(code, last) == .File_Tag && !strings.contains_rune(code.text[min(code.lexemes[last].end, cursor):cursor], '\n')
}

@(private = "file")
take_word :: proc(place: ^Place, cursor: int) {
	place.start, place.end = cursor, cursor
	for place.start > 0 && is_in_word(place.text[place.start - 1]) {
		place.start -= 1
	}
	for place.end < len(place.text) && is_in_word(place.text[place.end]) {
		place.end += 1
	}
	place.prefix = place.text[place.start:cursor]
}

@(private = "file")
is_in_word :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', '-', '/', ':':
		return true
	}
	return false
}

@(private = "file")
forget_a_dot_in_another_line :: proc(code: ^Code) {
	last := len(code.lexemes) - 1
	if kind_at(code, last) != .Period || code.start != code.end {
		return
	}
	if strings.contains_rune(code.text[code.lexemes[last].end:code.start], '\n') {
		code.lexemes[last].begins = is_block(innermost(code).bracket)
	}
}

@(private)
slot_after :: proc(code: ^Code, last: int) -> Slot {
	level := innermost(code)
	if last < 0 {
		return .Top_Level
	}
	lexeme := code.lexemes[last]
	if lexeme.begins {
		#partial switch level.bracket {
		case .Top:
			return .Top_Level
		case .Foreign:
			return .None
		}
		return .Statement
	}
	#partial switch lexeme.kind {
	case .Or_Break:
		return .Break
	case .Or_Continue:
		return .Continue
	}
	if ends_import(code, last) {
		return .None
	}
	if is_block(level.bracket) && ends_unroll(code, last) {
		return .Unrolled_Loop
	}
	if ends_operand(code, last) {
		return .Operator
	}
	#partial switch lexeme.kind {
	case .Period:
		return .Member if ends_operand(code, last - 1) else .Selector
	case .Arrow_Right:
		return .Type if is_after_parameters(code, last - 1) else .Method
	case .Hash:
		return .Directive
	case .At:
		return .Attribute
	case .Foreign:
		return .Foreign
	case .Break:
		return .Break
	case .Continue:
		return .Continue
	case .Else:
		return .Else if is_block(level.bracket) && !is_ternary(code, last) else .Expression
	case .Case:
		return .Case
	case .Colon:
		return slot_after_colon(code, last)
	case .Pointer, .Distinct, .Enum, .Bit_Field:
		return .Type
	case .Close_Bracket:
		return .Type
	case .Eq:
		#partial switch level.bracket {
		case .Attribute:
			return slot_of_attribute_value(code, last)
		case .Directive_Call:
			return .Unroll_Value if is_unroll_call(code, level.opening) else .Expression
		}
		return .Expression
	case .Close_Paren, .Return, .Where, .In, .Not_In, .Or_Else, .Auto_Cast:
		return .Expression
	case .If, .When, .For, .Switch:
		return .Expression
	case .Using:
		return .None if level.bracket == .Struct || level.bracket == .Parameters else .Expression
	case .Open_Paren, .Open_Bracket, .Open_Brace, .Comma, .Semicolon:
		return slot_of_part(code, lexeme.kind)
	case .Ellipsis:
		return .Type if level.bracket == .Parameters else .Expression
	case .Quo:
		return .Type if kind_at(code, last - 2) == .Dollar else .Expression
	case .Ident:
		return slot_after_directive(code, last)
	}
	is_operator := lexeme.kind > .B_Operator_Begin && lexeme.kind < .B_Operator_End && lexeme.kind != .Dollar
	return .Expression if is_operator else .None
}

@(private = "file")
ends_import :: proc(code: ^Code, last: int) -> bool {
	if kind_at(code, last) != .String {
		return false
	}
	return kind_at(code, last - 1) == .Import || kind_at(code, last - 1) == .Ident && kind_at(code, last - 2) == .Import
}

@(private = "file")
slot_of_attribute_value :: proc(code: ^Code, last: int) -> Slot {
	name := text_of(code, code.lexemes[last - 1]) if last > 0 else ""
	return .Procedure_Name if strings.has_prefix(name, "deferred_") else .Expression
}

@(private)
slot_before :: proc(code: ^Code, offset: int) -> Slot {
	#reverse for lexeme, i in code.lexemes {
		if lexeme.start == offset {
			return slot_after(code, i - 1)
		}
	}
	return .Expression
}

@(private = "file")
is_after_parameters :: proc(code: ^Code, last: int) -> bool {
	return kind_at(code, last) == .Close_Paren && code.lexemes[last].bracket == .Parameters
}

@(private = "file")
is_ternary :: proc(code: ^Code, last: int) -> bool {
	return !code.lexemes[last - 1].begins if last > 0 else false
}

@(private = "file")
slot_after_colon :: proc(code: ^Code, last: int) -> Slot {
	if code.lexemes[last].is_ternary {
		return .Expression
	}
	level := innermost(code)
	if level.colons >= 2 {
		return .Definition
	}
	#partial switch level.bracket {
	case .Struct, .Bit_Field, .Parameters, .Results:
		return .Type
	case .Top, .Block, .Foreign:
		return .Type if level.colons == 1 else .Expression
	}
	return .Expression
}

@(private = "file")
slot_of_part :: proc(code: ^Code, kind: tokenizer.Token_Kind) -> Slot {
	level := innermost(code)
	switch level.bracket {
	case .Call:
		return .Argument
	case .Directive_Call:
		if !is_unroll_call(code, level.opening) {
			return .Expression
		}
		return .Unroll_Count if kind == .Open_Paren else .Unroll_Argument
	case .Group, .Index, .Count:
		return .Expression
	case .Cast, .Assertion, .Type, .Union, .Results:
		return .Type
	case .Parameters:
		return .Type if has_unnamed_parameters(code) else .Parameter
	case .Struct:
		return .Struct_Field
	case .Literal:
		return .Literal
	case .Procedure_Group:
		return .Procedure_Name
	case .Attribute:
		return .Attribute
	case .Enum, .Bit_Field, .Libraries, .Foreign:
		return .None
	case .Top:
		return .None if level.header == .Invalid else .Expression
	case .Block:
		return .Case if level.is_case else .Expression
	}
	return .None
}

@(private = "file")
has_unnamed_parameters :: proc(code: ^Code) -> bool {
	level := innermost(code)
	if level.has_named_parts {
		return false
	}
	word := level.opening - 1
	if kind_at(code, word) == .String {
		word -= 1
	}
	if kind_at(code, word) != .Proc {
		return false
	}
	#partial switch kind_at(code, word - 1) {
	case .Colon:
		return kind_at(code, word - 2) != .Colon
	case .Close_Bracket, .Pointer:
		return true
	case .Ident:
		return is_directive(code, word - 1) && text_of(code, code.lexemes[word - 1]) == "type"
	}
	return false
}

@(private = "file")
slot_after_directive :: proc(code: ^Code, last: int) -> Slot {
	switch text_of(code, code.lexemes[last]) {
	case "type", "soa", "simd", "sparse", "row_major", "column_major":
		return .Type
	case "force_inline", "force_no_inline", "must_tail":
		return .Definition
	case "partial", "reverse", "no_bounds_check", "bounds_check", "no_type_assert", "type_assert":
		return .Statement if is_block(innermost(code).bracket) else .None
	case "any_int", "no_alias", "no_capture", "c_vararg", "const", "by_ptr", "no_broadcast", "subtype":
		return .Parameter if innermost(code).bracket == .Parameters else .Struct_Field
	}
	return .None
}
