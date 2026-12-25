package parameters

import "../../sema"
import "../../syntax"
import "core:odin/ast"

@(private)
Argument :: struct {
	node:        ^ast.Expr,
	value:       ^ast.Expr,
	name:        string,
	slot, count: int,
	is_spread:   bool,
}

@(private)
read_arguments :: proc(session: ^sema.Session, file: ^syntax.File, call: ^ast.Call_Expr) -> []Argument {
	arguments := make([]Argument, len(call.args))
	slot := 0
	for expression, i in call.args {
		argument := Argument{node = expression, value = expression, count = 1}
		if pair, is_pair := expression.derived.(^ast.Field_Value); is_pair {
			ident := identifier_of(pair.field)
			argument.name = ident.name if ident != nil else ""
			argument.value = pair.value
		} else {
			argument.slot = slot
			if !is_single_value(expression) {
				argument.count = max(1, sema.value_count_between(session, file, expression.pos.offset, expression.end.offset))
			}
			slot += argument.count
			argument.is_spread = call.ellipsis.kind == .Ellipsis && call.ellipsis.pos.offset < expression.pos.offset && (i == 0 || call.args[i - 1].end.offset <= call.ellipsis.pos.offset)
		}
		arguments[i] = argument
	}
	return arguments
}

@(private = "file")
is_single_value :: proc(expression: ^ast.Expr) -> bool {
	#partial switch _ in expression.derived {
	case ^ast.Ident, ^ast.Basic_Lit, ^ast.Selector_Expr, ^ast.Implicit_Selector_Expr, ^ast.Comp_Lit, ^ast.Unary_Expr, ^ast.Binary_Expr:
		return true
	}
	return false
}

@(private)
parameter_of :: proc(parameters: []Parameter, argument: Argument) -> int {
	if argument.name != "" {
		for parameter, i in parameters {
			if parameter.name == argument.name {
				return i
			}
		}
		return -1
	}
	for parameter, i in parameters {
		if parameter.is_variadic && argument.slot >= i {
			return i
		}
	}
	return argument.slot if argument.slot < len(parameters) else -1
}

@(private)
call_list :: proc(code: string, call: ^ast.Call_Expr, arguments: []Argument) -> List {
	spans := make([]Span, len(arguments))
	for argument, i in arguments {
		start, end := syntax.extent_of(argument.node)
		if argument.is_spread {
			start = call.ellipsis.pos.offset
		}
		spans[i] = {start, end}
	}
	return {code, call.open.offset, call.close.offset, spans}
}
