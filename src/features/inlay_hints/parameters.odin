package inlay_hints

import "../../lsp"
import "../../sema"
import "core:odin/ast"
import "core:strings"

@(private)
hint_arguments :: proc(hinting: ^Hinting, call: ^ast.Call_Expr) {
	if len(call.args) == 0 || call.end.offset < hinting.start || call.pos.offset > hinting.end {
		return
	}
	parameters, is_variadic, has_receiver := sema.call_written(hinting.reading, call)
	if len(parameters) == 0 || is_built_in(hinting, parameters) || len(call.args) == 1 && !is_bare_constant(call.args[0]) {
		return
	}
	position := 1 if has_receiver else 0
	for argument in call.args {
		if _, is_named := argument.derived.(^ast.Field_Value); is_named || position >= len(parameters) {
			return
		}
		parameter := parameters[position]
		values := sema.values_written(hinting.reading, argument)
		if values == 1 && !says_itself(parameter, argument) && !type_says_it(hinting, parameter, argument) {
			add_parameter_hint(hinting, parameter, argument)
		}
		if .Variadic in parameter.flags || .C_Variadic in parameter.flags || is_variadic && position == len(parameters) - 1 {
			return
		}
		position += values
	}
}

@(private = "file")
is_built_in :: proc(hinting: ^Hinting, parameters: []^sema.Symbol) -> bool {
	package_ := parameters[0].package_
	return package_ != nil && sema.is_runtime(hinting.reading, package_)
}

@(private = "file")
is_bare_constant :: proc(argument: ^ast.Expr) -> bool {
	ident, is_ident := argument.derived.(^ast.Ident)
	return is_ident && (ident.name == "true" || ident.name == "false" || ident.name == "nil")
}

@(private = "file")
is_bare_value :: proc(argument: ^ast.Expr) -> bool {
	written := argument
	if unary, is_unary := written.derived.(^ast.Unary_Expr); is_unary {
		written = unary.expr
	}
	literal, is_literal := written.derived.(^ast.Basic_Lit)
	return is_literal && literal.tok.kind != .String && literal.tok.kind != .Rune || is_bare_constant(written)
}

@(private = "file")
says_itself :: proc(parameter: ^sema.Symbol, argument: ^ast.Expr) -> bool {
	name := parameter.name
	if name == "" || name == "_" || name == "args" || parameter.kind == .Type {
		return true
	}
	if literal, is_literal := argument.derived.(^ast.Basic_Lit); is_literal && literal.tok.kind == .String && name == "fmt" {
		return true
	}
	if says_nothing(name) && !is_bare_value(argument) {
		return true
	}
	said := last_word(argument)
	if len(said) < len(name) || !strings.equal_fold(said[len(said) - len(name):], name) {
		return false
	}
	before := len(said) - len(name)
	return before == 0 || said[before - 1] == '_' || said[before] >= 'A' && said[before] <= 'Z' && said[before - 1] >= 'a' && said[before - 1] <= 'z'
}

@(private = "file")
says_nothing :: proc(name: string) -> bool {
	for character in name[1:] {
		if character < '0' || character > '9' {
			return false
		}
	}
	return true
}

@(private = "file")
type_says_it :: proc(hinting: ^Hinting, parameter: ^sema.Symbol, argument: ^ast.Expr) -> bool {
	#partial switch _ in argument.derived {
	case ^ast.Basic_Lit, ^ast.Implicit_Selector_Expr:
		return false
	}
	return is_same_word(sema.type_name_written(hinting.reading, argument), parameter.name)
}

@(private = "file")
is_same_word :: proc(type_name, name: string) -> bool {
	written, _ := strings.remove_all(type_name, "_", context.temp_allocator)
	wanted, _ := strings.remove_all(name, "_", context.temp_allocator)
	return written != "" && strings.equal_fold(written, wanted)
}

@(private = "file")
last_word :: proc(argument: ^ast.Expr) -> string {
	written := argument
	for written != nil {
		#partial switch node in written.derived {
		case ^ast.Ident:
			return node.name
		case ^ast.Selector_Expr:
			written = node.field
		case ^ast.Implicit_Selector_Expr:
			return node.field.name
		case ^ast.Paren_Expr:
			written = node.expr
		case ^ast.Unary_Expr:
			written = node.expr
		case ^ast.Deref_Expr:
			written = node.expr
		case ^ast.Call_Expr:
			written = node.expr
		case ^ast.Type_Cast:
			written = node.expr
		case ^ast.Auto_Cast:
			written = node.expr
		case ^ast.Type_Assertion:
			written = node.expr
		case ^ast.Slice_Expr:
			written = node.expr
		case ^ast.Index_Expr:
			written = node.expr
		case:
			return ""
		}
	}
	return ""
}

@(private = "file")
add_parameter_hint :: proc(hinting: ^Hinting, parameter: ^sema.Symbol, argument: ^ast.Expr) {
	position, is_wanted := position_of(hinting, argument.pos.offset)
	if !is_wanted {
		return
	}
	parts := make([]lsp.Inlay_Hint_Label_Part, 2)
	parts[0] = {parameter.name, location_of_symbol(hinting, parameter)}
	parts[1] = {value = ":"}
	append(&hinting.hints, lsp.Inlay_Hint{position = position, label = parts, kind = .Parameter, padding_right = true})
}
