package hover

import "../../sema"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:strings"
import "core:unicode/utf8"

@(private = "file")
FIRST_NUMBER_WORTH_HEXADECIMAL :: 10

@(private = "file")
MAX_TEXT_LENGTH :: 200

@(private)
add_value :: proc(sheet: ^Sheet, subject: ^Subject) {
	session := &subject.ctx.resolver
	symbol := subject.symbol
	type := sema.type_of(session, symbol)
	if .Enum_Value in symbol.flags {
		add_fact(sheet, "Value of `%s`: %s", sema.shown_text_of_type(session, type), described_number(symbol.value, ""))
		return
	}
	if symbol.kind != .Constant || is_set(type) {
		return
	}
	if call := config_behind(symbol); call != nil {
		add_configured_value(sheet, subject, call, symbol.file.text, symbol.value)
		return
	}
	if name := name_in_enum(type, symbol.value); name != "" {
		add_fact(sheet, "Value: `.%s` = %s", name, described_number(symbol.value, ""))
		return
	}
	if text := described_value(symbol.value, source_of_value(symbol)); text != "" {
		add_fact(sheet, "Value: %s", text)
	}
}

@(private)
described_value :: proc(value: sema.Value, source: string) -> string {
	#partial switch known in value {
	case i128:
		return described_number(value, source)
	case string:
		end := min(len(known), MAX_TEXT_LENGTH)
		for end < len(known) && end > 0 && !utf8.rune_start(known[end]) {
			end -= 1
		}
		quoted := in_code(fmt.aprintf("%q", known[:end]))
		switch {
		case end < len(known):
			return fmt.aprintf("%s and %d more bytes", quoted, len(known) - end)
		case quoted == in_code(source) || strings.has_prefix(source, "`") && len(source) == len(known) + 2:
			return ""
		}
		return quoted
	case bool, f64:
		text := sema.text_of_value(value)
		return "" if text == source else in_code(text)
	}
	return ""
}

@(private = "file")
described_number :: proc(value: sema.Value, source: string) -> string {
	number, is_whole := value.(i128)
	if !is_whole {
		return "unknown"
	}
	decimal := fmt.aprintf("`%d`", number)
	is_literal := strings.trim(decimal, "`") == source
	if number < FIRST_NUMBER_WORTH_HEXADECIMAL || strings.has_prefix(source, "0x") {
		return "" if is_literal else decimal
	}
	return fmt.aprintf("%s = `0x%x`", decimal, number)
}

@(private)
in_code :: proc(text: string) -> string {
	return strings.concatenate({"`` ", text, " ``"}) if strings.contains(text, "`") else strings.concatenate({"`", text, "`"})
}

@(private = "file")
name_in_enum :: proc(type: ^sema.Type, value: sema.Value) -> string {
	number, is_whole := value.(i128)
	base := sema.base_type(type)
	if !is_whole || base == nil {
		return ""
	}
	enumeration, _ := base.variant.(sema.Enum)
	for candidate in enumeration.values {
		if known, is_known := candidate.value.(i128); is_known && known == number {
			return candidate.name
		}
	}
	return ""
}

@(private = "file")
is_set :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	_, is_bit_set := base.variant.(sema.Bit_Set)
	return is_bit_set
}

@(private = "file")
source_of_value :: proc(symbol: ^sema.Symbol) -> string {
	value := written_value(symbol)
	return syntax.source_of(symbol.file, value) if value != nil else ""
}

@(private = "file")
config_behind :: proc(symbol: ^sema.Symbol) -> ^ast.Call_Expr {
	value := written_value(symbol)
	if value == nil {
		return nil
	}
	call, is_call := value.derived.(^ast.Call_Expr)
	return call if is_call && is_config(call) else nil
}

@(private = "file")
written_value :: proc(symbol: ^sema.Symbol) -> ^ast.Expr {
	if symbol.node == nil {
		return nil
	}
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	if !is_declaration || symbol.index >= len(declaration.values) {
		return nil
	}
	return declaration.values[symbol.index]
}
