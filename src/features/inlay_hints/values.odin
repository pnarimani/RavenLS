package inlay_hints

import "../../lsp"
import "../../sema"
import "core:odin/ast"
import "core:strings"

@(private)
hint_enum :: proc(hinting: ^Hinting, enumeration: ^ast.Enum_Type) {
	for member in sema.enum_members_written(hinting.reading, enumeration) {
		_, is_written := member.node.derived.(^ast.Field_Value)
		if _, is_known := member.value.(i128); is_known && !is_written {
			add_value_hint(hinting, member.ident.end.offset, sema.text_of_value(member.value))
		}
	}
}

@(private)
hint_constants :: proc(hinting: ^Hinting, declaration: ^ast.Value_Decl) {
	if len(declaration.names) != len(declaration.values) {
		return
	}
	for name, i in declaration.names {
		value := declaration.values[i]
		ident, is_ident := name.derived.(^ast.Ident)
		if !is_ident || is_written_out(hinting, value) {
			continue
		}
		symbol := sema.symbol_written(hinting.reading, ident)
		if symbol == nil || symbol.kind != .Constant || is_set_of_names(sema.type_of(&hinting.ctx.resolver, symbol)) {
			continue
		}
		#partial switch _ in symbol.value {
		case bool, i128, f64, string:
			add_value_hint(hinting, value.end.offset, sema.text_of_value(symbol.value))
		}
	}
}

@(private = "file")
is_written_out :: proc(hinting: ^Hinting, expression: ^ast.Expr) -> bool {
	if is_literal(expression) {
		return true
	}
	written := ast.unparen_expr(expression)
	if written == nil {
		return false
	}
	#partial switch node in written.derived {
	case ^ast.Type_Cast:
		return is_written_out(hinting, node.expr)
	case ^ast.Call_Expr:
		return len(node.args) == 1 && sema.is_type_written(hinting.reading, node.expr) && is_written_out(hinting, node.args[0])
	}
	return false
}

@(private = "file")
is_set_of_names :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	#partial switch _ in base.variant {
	case sema.Enum, sema.Bit_Set:
		return true
	}
	return false
}

@(private = "file")
add_value_hint :: proc(hinting: ^Hinting, offset: int, value: string) {
	position, is_wanted := position_of(hinting, offset)
	if !is_wanted {
		return
	}
	shown, _ := cut(value, nil)
	parts := make([]lsp.Inlay_Hint_Label_Part, 1)
	parts[0] = {value = strings.concatenate({"= ", shown})}
	append(&hinting.hints, lsp.Inlay_Hint{position = position, label = parts, tooltip = value if shown != value else "", padding_left = true})
}
