package index

import "../syntax"
import "../workspace"
import "core:odin/ast"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"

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

Outside :: struct {
	data:      rawptr,
	declaring: proc(data: rawptr, from: ^syntax.File, alias, name: string) -> (^syntax.File, bool),
}

Assumptions :: map[string]bool

@(private)
Open :: struct {
	is_open:             bool,
	is_tainted:          bool,
	keeps_unknown_names: bool,
	reads_defines:       bool,
	assumed:             Assumptions,
	outside:             Outside,
}

assume_along :: proc(assumed: ^Assumptions, file: ^syntax.File, path: []^ast.Node, settings: ^workspace.Settings, outside: Outside) {
	collector := open_collector(file, settings, {}, outside)
	for node, i in path {
		choice := node.derived.(^ast.When_Stmt) or_continue
		if i + 1 >= len(path) {
			continue
		}
		switch path[i + 1] {
		case cast(^ast.Node)choice.body:
			steps := MAX_STEPS
			assume(&collector, assumed, choice.cond, true, &steps)
		case cast(^ast.Node)choice.else_stmt:
			steps := MAX_STEPS
			assume(&collector, assumed, choice.cond, false, &steps)
		}
	}
}

is_present :: proc(file: ^syntax.File, name: string, path: []^ast.Node, settings: ^workspace.Settings, assumed: Assumptions, outside: Outside, is_local := false, reads_defines := false) -> bool {
	collector := open_collector(file, settings, assumed, outside)
	collector.open.keeps_unknown_names = is_local
	collector.open.reads_defines = reads_defines
	is_covered := false
	for node, i in path {
		choice := node.derived.(^ast.When_Stmt) or_continue
		if i + 1 >= len(path) {
			continue
		}
		is_chained := false
		if i > 0 {
			outer, is_nested := path[i - 1].derived.(^ast.When_Stmt)
			is_chained = is_nested && cast(^ast.Node)outer.else_stmt == node
		}
		if !is_chained {
			is_covered = name != "" && is_in_every_branch(choice, name)
		}
		if is_covered {
			continue
		}
		collector.open.is_tainted = false
		taken: Truth
		switch path[i + 1] {
		case cast(^ast.Node)choice.body:
			taken = truth_of(&collector, choice.cond)
		case cast(^ast.Node)choice.else_stmt:
			taken = opposite_of(truth_of(&collector, choice.cond))
		case:
			continue
		}
		if taken == .False || taken == .Unknown && collector.open.is_tainted {
			return false
		}
	}
	return true
}

@(private)
is_in_every_branch :: proc(choice: ^ast.When_Stmt, name: string) -> bool {
	return declares_surely(choice.body, name) && declares_surely(choice.else_stmt, name)
}

@(private = "file")
declares_surely :: proc(branch: ^ast.Stmt, name: string) -> bool {
	if branch == nil {
		return false
	}
	#partial switch node in branch.derived {
	case ^ast.When_Stmt:
		return is_in_every_branch(node, name)
	case ^ast.Block_Stmt:
		for statement in node.stmts {
			if declares_surely(statement, name) {
				return true
			}
		}
	case ^ast.Foreign_Block_Decl:
		return declares_surely(node.body, name)
	case ^ast.Value_Decl:
		for declared in node.names {
			if ident, is_ident := declared.derived.(^ast.Ident); is_ident && ident.name == name {
				return true
			}
		}
	}
	return false
}

@(private)
depends_on_flags :: proc(collector: ^Collector, condition: ^ast.Expr) -> bool {
	probe := open_collector(collector.file, collector.settings, {}, {})
	return truth_of(&probe, condition) == .Unknown && probe.open.is_tainted
}

@(private = "file")
open_collector :: proc(file: ^syntax.File, settings: ^workspace.Settings, assumed: Assumptions, outside: Outside) -> Collector {
	return {
		file     = file,
		tree     = syntax.tree(file),
		settings = settings,
		open     = {is_open = true, assumed = assumed, outside = outside},
	}
}

@(private = "file")
assume :: proc(collector: ^Collector, assumed: ^Assumptions, condition: ^ast.Expr, is_true: bool, steps: ^int) {
	if condition == nil || steps^ == 0 {
		return
	}
	steps^ -= 1
	collector.open.is_tainted = false
	if truth_of(collector, condition) == .Unknown && collector.open.is_tainted {
		assumed[key_of_condition(collector, condition)] = is_true
	}
	#partial switch node in condition.derived {
	case ^ast.Paren_Expr:
		assume(collector, assumed, node.expr, is_true, steps)
	case ^ast.Unary_Expr:
		if node.op.kind == .Not {
			assume(collector, assumed, node.expr, !is_true, steps)
		}
	case ^ast.Binary_Expr:
		if node.op.kind == .Cmp_And && is_true || node.op.kind == .Cmp_Or && !is_true {
			assume(collector, assumed, node.left, is_true, steps)
			assume(collector, assumed, node.right, is_true, steps)
		}
	case ^ast.Ident:
		if declaring, is_found := file_declaring(collector, "", node.name); is_found {
			if value := written_value(syntax.tree(declaring).decls[:], node.name); value != nil {
				other := open_collector(declaring, collector.settings, {}, collector.open.outside)
				assume(&other, assumed, value, is_true, steps)
			}
		}
	}
}

@(private = "file")
written_value :: proc(statements: []^ast.Stmt, name: string) -> ^ast.Expr {
	for statement in statements {
		declaration := statement.derived.(^ast.Value_Decl) or_continue
		if declaration.is_mutable {
			continue
		}
		for declared, i in declaration.names {
			if ident, is_ident := declared.derived.(^ast.Ident); is_ident && ident.name == name && i < len(declaration.values) {
				return declaration.values[i]
			}
		}
	}
	return nil
}

@(private = "file")
file_declaring :: proc(collector: ^Collector, alias, name: string) -> (^syntax.File, bool) {
	if alias == "" {
		for statement in collector.tree.decls {
			if declares(statement, name) {
				return collector.file, true
			}
		}
	}
	if collector.open.outside.declaring == nil {
		return nil, false
	}
	return collector.open.outside.declaring(collector.open.outside.data, collector.file, alias, name)
}

@(private = "file")
key_of_constant :: proc(collector: ^Collector, alias, name: string) -> string {
	declaring, is_found := file_declaring(collector, alias, name)
	directory := workspace.directory_of(declaring.path if is_found else collector.file.path)
	return strings.concatenate({directory, "\x00", name}, context.temp_allocator)
}

@(private = "file")
key_of_condition :: proc(collector: ^Collector, condition: ^ast.Expr) -> string {
	#partial switch node in condition.derived {
	case ^ast.Ident:
		return node.name if is_opt_in_flag(node.name) else key_of_constant(collector, "", node.name)
	case ^ast.Selector_Expr:
		if alias, is_ident := node.expr.derived.(^ast.Ident); is_ident && node.field != nil {
			return key_of_constant(collector, alias.name, node.field.name)
		}
	case ^ast.Call_Expr:
		if directive, is_directive := node.expr.derived.(^ast.Basic_Directive); is_directive && directive.name == "config" && len(node.args) > 0 {
			if name, is_ident := node.args[0].derived.(^ast.Ident); is_ident {
				return strings.concatenate({"#config\x00", name.name}, context.temp_allocator)
			}
		}
	}
	written := collector.file.text[clamp(condition.pos.offset, 0, len(collector.file.text)):clamp(condition.end.offset, 0, len(collector.file.text))]
	compact, _ := strings.remove_all(written, " ", context.temp_allocator)
	return strings.concatenate({"=", compact}, context.temp_allocator)
}

@(private = "file")
value_declared_elsewhere :: proc(collector: ^Collector, alias, name: string, steps: ^int) -> Value {
	declaring, is_found := file_declaring(collector, alias, name)
	if !is_found || declaring == collector.file {
		collector.open.is_tainted ||= !collector.open.keeps_unknown_names
		return nil
	}
	file, tree := collector.file, collector.tree
	defer collector.file, collector.tree = file, tree
	collector.file, collector.tree = declaring, syntax.tree(declaring)
	value, is_declared := value_declared_in(collector, collector.tree.decls[:], name, steps)
	collector.open.is_tainted ||= !is_declared
	return value
}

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
	if len(collector.open.assumed) > 0 {
		if known, is_assumed := collector.open.assumed[key_of_condition(collector, expression)]; is_assumed {
			return known
		}
	}
	#partial switch node in expression.derived {
	case ^ast.Selector_Expr:
		if alias, is_ident := node.expr.derived.(^ast.Ident); collector.open.is_open && is_ident && node.field != nil {
			return value_declared_elsewhere(collector, alias.name, node.field.name, steps)
		}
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
		if collector.open.is_open && !collector.open.reads_defines {
			collector.open.is_tainted = true
			return nil
		}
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
	if collector.open.is_open && is_opt_in_flag(name) {
		collector.open.is_tainted = true
		return nil
	}
	if value := value_of_build_constant(collector.settings, name); value != nil {
		return value
	}
	value, is_declared := value_declared_in(collector, collector.tree.decls[:], name, steps)
	if !is_declared && collector.open.is_open && !is_predeclared(name) && !is_compiler_constant(name) {
		return value_declared_elsewhere(collector, "", name, steps)
	}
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
