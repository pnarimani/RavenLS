package index

import "../syntax"
import "../workspace"
import "core:odin/ast"
import "core:reflect"
import "core:slice"
import "core:strconv"

Truth :: enum {
	Unknown,
	False,
	True,
}

@(private)
Enumerator :: distinct string

@(private)
Value :: union {
	bool,
	i64,
	string,
	Enumerator,
}

@(private = "file")
MAX_STEPS :: 1_000

truth_along :: proc(file: ^syntax.File, path: []^ast.Node, settings: ^workspace.Settings) -> (truth: Truth, is_branched: bool) {
	collector := Collector {
		file     = file,
		tree     = syntax.tree(file),
		settings = settings,
	}
	truth = .True
	for node, i in path {
		choice := node.derived.(^ast.When_Stmt) or_continue
		if i + 1 >= len(path) {
			continue
		}
		taken: Truth
		switch path[i + 1] {
		case cast(^ast.Node)choice.body:
			taken = truth_of(&collector, choice.cond)
		case cast(^ast.Node)choice.else_stmt:
			taken = opposite_of(truth_of(&collector, choice.cond))
		case:
			continue
		}
		is_branched = true
		if taken == .False {
			return .False, true
		}
		if taken == .Unknown {
			truth = .Unknown
		}
	}
	return
}

@(private = "file")
opposite_of :: proc(truth: Truth) -> Truth {
	switch truth {
	case .True:
		return .False
	case .False:
		return .True
	case .Unknown:
	}
	return .Unknown
}

@(private)
truth_of :: proc(collector: ^Collector, condition: ^ast.Expr) -> Truth {
	steps := MAX_STEPS
	value, is_known := evaluate(collector, condition, &steps).(bool)
	if !is_known {
		return .Unknown
	}
	return .True if value else .False
}

@(private)
choose_value :: proc(collector: ^Collector, value: ^ast.Expr) -> ^ast.Expr {
	chosen := value
	for {
		choice := chosen.derived.(^ast.Ternary_When_Expr) or_break
		switch truth_of(collector, choice.cond) {
		case .True:
			chosen = choice.x
		case .False:
			chosen = choice.y
		case .Unknown:
			return chosen
		}
	}
	return chosen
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
	case ^ast.Ternary_When_Expr:
		return choose(collector, node.cond, node.x, node.y, steps)
	case ^ast.Ternary_If_Expr:
		return choose(collector, node.cond, node.x, node.y, steps)
	case ^ast.Call_Expr:
		if callee, is_named := node.expr.derived.(^ast.Ident); is_named && callee.name == "size_of" && len(node.args) == 1 {
			#partial switch type in node.args[0].derived {
			case ^ast.Ident:
				return size_of_type(collector.settings.target, type.name)
			case ^ast.Selector_Expr:
				return size_of_type(collector.settings.target, type.field.name)
			}
			return nil
		}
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
choose :: proc(collector: ^Collector, condition, first, second: ^ast.Expr, steps: ^int) -> Value {
	is_true, is_known := evaluate(collector, condition, steps).(bool)
	if !is_known {
		return nil
	}
	return evaluate(collector, first if is_true else second, steps)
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
	if value := value_of_build_constant(collector.settings, name); value != nil {
		return value
	}
	value, _ := value_declared_in(collector, collector.tree.decls[:], name, steps)
	return value
}

@(private = "file")
value_declared_in :: proc(collector: ^Collector, statements: []^ast.Stmt, name: string, steps: ^int) -> (value: Value, is_declared: bool) {
	for statement in statements {
		if declaration, is_declaration := statement.derived.(^ast.Value_Decl); is_declaration && !declaration.is_mutable {
			for declared, i in declaration.names {
				if ident, is_ident := declared.derived.(^ast.Ident); is_ident && ident.name == name && i < len(declaration.values) {
					return evaluate(collector, declaration.values[i], steps), true
				}
			}
		}
	}
	for statement in statements {
		choice := statement.derived.(^ast.When_Stmt) or_continue
		if !declares(choice, name) {
			continue
		}
		is_true, is_known := evaluate(collector, choice.cond, steps).(bool)
		if !is_known {
			return nil, true
		}
		branch := choice.body if is_true else choice.else_stmt
		if branch == nil {
			continue
		}
		if value, is_declared = value_declared_in(collector, statements_of(&branch), name, steps); is_declared {
			return
		}
	}
	return
}

@(private = "file")
statements_of :: proc(branch: ^^ast.Stmt) -> []^ast.Stmt {
	if block, is_block := branch^.derived.(^ast.Block_Stmt); is_block {
		return block.stmts
	}
	return slice.from_ptr(branch, 1)
}

@(private = "file")
declares :: proc(branch: ^ast.Stmt, name: string) -> bool {
	if branch == nil {
		return false
	}
	#partial switch node in branch.derived {
	case ^ast.When_Stmt:
		return declares(node.body, name) || declares(node.else_stmt, name)
	case ^ast.Block_Stmt:
		for statement in node.stmts {
			if declares(statement, name) {
				return true
			}
		}
	case ^ast.Value_Decl:
		for declared in node.names {
			if ident, is_ident := declared.derived.(^ast.Ident); is_ident && ident.name == name {
				return true
			}
		}
	}
	return false
}
