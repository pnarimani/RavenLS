package index

import "../workspace"
import "core:odin/ast"
import "core:reflect"
import "core:strconv"
import "core:strings"

@(private)
Truth :: enum {
	Unknown,
	False,
	True,
}

@(private = "file")
Enumerator :: distinct string

@(private = "file")
Value :: union {
	bool,
	i64,
	string,
	Enumerator,
}

@(private = "file")
MAX_STEPS :: 1_000

@(private)
truth_of :: proc(collector: ^Collector, condition: ^ast.Expr) -> Truth {
	steps := MAX_STEPS
	value, is_known := evaluate(collector, condition, &steps).(bool)
	if !is_known {
		return .Unknown
	}
	return .True if value else .False
}

@(private = "file")
evaluate :: proc(collector: ^Collector, expression: ^ast.Expr, steps: ^int) -> Value {
	if expression == nil || steps^ == 0 {
		return nil
	}
	steps^ -= 1
	#partial switch node in expression.derived {
	case ^ast.Paren_Expr:
		return evaluate(collector, node.expr, steps)
	case ^ast.Implicit_Selector_Expr:
		return Enumerator(node.field.name)
	case ^ast.Basic_Lit:
		return value_of_literal(node)
	case ^ast.Ident:
		return value_of_name(collector, node.name, steps)
	case ^ast.Unary_Expr:
		operand := evaluate(collector, node.expr, steps)
		#partial switch content in operand {
		case bool:
			if node.op.kind == .Not {
				return !content
			}
		case i64:
			if node.op.kind == .Sub {
				return -content
			}
		}
	case ^ast.Binary_Expr:
		return combine(evaluate(collector, node.left, steps), evaluate(collector, node.right, steps), node)
	case ^ast.Call_Expr:
		directive, is_directive := node.expr.derived.(^ast.Basic_Directive)
		if !is_directive || directive.name != "config" || len(node.args) != 2 {
			return nil
		}
		name := node.args[0].derived.(^ast.Ident) or_break
		for define in collector.settings.defines {
			if define.name == name.name {
				return value_of_define(define)
			}
		}
		return evaluate(collector, node.args[1], steps)
	}
	return nil
}

@(private = "file")
combine :: proc(left, right: Value, node: ^ast.Binary_Expr) -> Value {
	#partial switch node.op.kind {
	case .Cmp_And:
		if left == Value(false) || right == Value(false) {
			return false
		}
		return true if left == Value(true) && right == Value(true) else nil
	case .Cmp_Or:
		if left == Value(true) || right == Value(true) {
			return true
		}
		return false if left == Value(false) && right == Value(false) else nil
	}
	if left == nil || right == nil || reflect.union_variant_typeid(left) != reflect.union_variant_typeid(right) {
		return nil
	}
	#partial switch node.op.kind {
	case .Cmp_Eq:
		return left == right
	case .Not_Eq:
		return left != right
	}
	a, is_number := left.(i64)
	if !is_number {
		return nil
	}
	b := right.(i64)
	#partial switch node.op.kind {
	case .Lt:
		return a < b
	case .Lt_Eq:
		return a <= b
	case .Gt:
		return a > b
	case .Gt_Eq:
		return a >= b
	}
	return nil
}

@(private = "file")
value_of_literal :: proc(node: ^ast.Basic_Lit) -> Value {
	#partial switch node.tok.kind {
	case .Integer:
		if number, is_valid := strconv.parse_i64(node.tok.text); is_valid {
			return number
		}
	case .String:
		if len(node.tok.text) >= 2 {
			return node.tok.text[1:len(node.tok.text) - 1]
		}
	}
	return nil
}

@(private = "file")
value_of_define :: proc(define: workspace.Define) -> Value {
	switch define.value {
	case "true":
		return true
	case "false":
		return false
	}
	if number, is_valid := strconv.parse_i64(define.value); is_valid {
		return number
	}
	return define.value
}

@(private = "file")
value_of_name :: proc(collector: ^Collector, name: string, steps: ^int) -> Value {
	switch name {
	case "true":
		return true
	case "false":
		return false
	case "ODIN_OS":
		return Enumerator(reflect.enum_string(collector.settings.target.os))
	case "ODIN_ARCH":
		return Enumerator(reflect.enum_string(collector.settings.target.arch))
	case "ODIN_OS_STRING":
		return strings.to_lower(reflect.enum_string(collector.settings.target.os), context.temp_allocator)
	case "ODIN_ARCH_STRING":
		return reflect.enum_string(collector.settings.target.arch)
	}
	for statement in collector.tree.decls {
		declaration := statement.derived.(^ast.Value_Decl) or_continue
		if declaration.is_mutable {
			continue
		}
		for declared, i in declaration.names {
			if ident, is_ident := declared.derived.(^ast.Ident); is_ident && ident.name == name && i < len(declaration.values) {
				return evaluate(collector, declaration.values[i], steps)
			}
		}
	}
	return nil
}
