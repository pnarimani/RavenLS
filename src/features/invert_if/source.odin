package invert_if

import "../../index"
import "../../sema"
import "../../syntax"
import "../../usages"
import "../../workspace"
import "core:odin/ast"

@(private = "file", rodata)
USUAL_TARGETS := []string{"windows_amd64", "linux_amd64", "darwin_arm64", "js_wasm32"}

@(private = "file")
MAX_TYPE_DEPTH :: 4

@(private)
Source :: struct {
	file:        ^syntax.File,
	session:     ^sema.Session,
	declaration: ^ast.Node,
	names:       map[int]^sema.Symbol,
	is_named:    bool,
	is_built:    bool,
}

@(private)
Blocking_Call :: struct {
	name:       string,
	is_unknown: bool,
}

@(private)
source_of_choice :: proc(search: ^usages.Search, file: ^syntax.File, path: []^ast.Node) -> Source {
	source := Source{file = file, session = usages.session_for(search, file), declaration = path[0]}
	is_in_a_build := source.session != search.resolver || index.is_active(file, search.view.settings.target)
	source.is_built = is_in_a_build && is_in_built_branches(&source, path)
	return source
}

@(private = "file")
is_in_built_branches :: proc(source: ^Source, path: []^ast.Node) -> bool {
	for node, i in path[:len(path) - 1] {
		choice := node.derived.(^ast.When_Stmt) or_continue
		child := path[i + 1]
		if child != cast(^ast.Node)choice.body && child != cast(^ast.Node)choice.else_stmt {
			continue
		}
		value, is_known := sema.value_between(source.session, source.file, choice.cond.pos.offset, choice.cond.end.offset).(bool)
		if !is_known || value != (child == cast(^ast.Node)choice.body) {
			return false
		}
	}
	return true
}

@(private)
blocking_call_in :: proc(source: ^Source, root: ^ast.Node, nodes: []^ast.Node) -> (blocking: Blocking_Call, found: bool) {
	calls := make([dynamic]^ast.Call_Expr)
	for node in nodes {
		if node != nil {
			collect_calls(&calls, node)
		}
	}
	if len(calls) == 0 {
		return
	}
	symbols := symbols_of(source, root)
	for call in calls {
		callee := callee_of(call)
		if callee == nil {
			continue
		}
		symbol := symbols[callee.pos.offset]
		if symbol == nil || !source.is_built {
			return {callee.name, true}, true
		}
		if sema.runs_later(source.session, symbol) {
			return {callee.name, false}, true
		}
	}
	return
}

@(private)
is_field_name :: proc(source: ^Source, name: ^ast.Expr) -> bool {
	if !source.is_built {
		return false
	}
	if !source.is_named {
		source.names = symbols_of(source, source.declaration)
		source.is_named = true
	}
	symbol := source.names[name.pos.offset]
	return symbol != nil && symbol.kind == .Field
}

@(private)
callee_symbol :: proc(source: ^Source, call: ^ast.Call_Expr) -> ^sema.Symbol {
	callee := callee_of(call)
	if callee == nil || !source.is_built {
		return nil
	}
	symbols := symbols_of(source, call)
	return symbols[callee.pos.offset]
}

@(private = "file")
symbols_of :: proc(source: ^Source, node: ^ast.Node, file: ^syntax.File = nil) -> (symbols: map[int]^sema.Symbol) {
	names := sema.names_of_declaration(source.session, file if file != nil else source.file, node) or_else nil
	for written in names {
		symbols[written.name.pos.offset] = written.symbol
	}
	return
}

@(private)
callee_of :: proc(call: ^ast.Call_Expr) -> ^ast.Ident {
	#partial switch node in ast.unparen_expr(call.expr).derived {
	case ^ast.Ident:
		return node
	case ^ast.Selector_Expr:
		return node.field
	}
	return nil
}

@(private = "file")
collect_calls :: proc(calls: ^[dynamic]^ast.Call_Expr, node: ^ast.Node) {
	visitor := ast.Visitor {
		data = calls,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			#partial switch found in node.derived {
			case ^ast.Block_Stmt, ^ast.Proc_Lit, ^ast.If_Stmt, ^ast.For_Stmt, ^ast.Range_Stmt, ^ast.Unroll_Range_Stmt, ^ast.Switch_Stmt, ^ast.Type_Switch_Stmt:
				return nil
			case ^ast.When_Stmt:
				for branch in ([]^ast.Stmt{found.body, found.else_stmt}) {
					if branch == nil {
						continue
					}
					if block, is_block := branch.derived.(^ast.Block_Stmt); is_block {
						for statement in block.stmts {
							ast.walk(visitor, statement)
						}
					}
				}
				return nil
			case ^ast.Call_Expr:
				append((^[dynamic]^ast.Call_Expr)(visitor.data), found)
			}
			return visitor
		},
	}
	ast.walk(&visitor, node)
}

@(private)
is_declared_differently_elsewhere :: proc(source: ^Source, expression: ^ast.Expr, type: ^sema.Type) -> bool {
	current := type
	for current != nil {
		named := current.variant.(sema.Named) or_break
		if is_conditional(source, named.symbol) {
			return true
		}
		current = named.base
	}
	explored := make(map[^sema.Symbol]int)
	for _, symbol in symbols_of(source, expression) {
		if is_uncertain(source, &explored, symbol, 0) {
			return true
		}
	}
	return false
}

@(private = "file")
is_uncertain :: proc(source: ^Source, explored: ^map[^sema.Symbol]int, symbol: ^sema.Symbol, depth: int) -> bool {
	if symbol == nil || symbol.node == nil || depth > MAX_TYPE_DEPTH {
		return false
	}
	if seen_at, is_seen := explored[symbol]; is_seen && seen_at <= depth {
		return false
	}
	explored[symbol] = depth
	if is_conditional(source, symbol) {
		return true
	}
	written: [dynamic]^ast.Expr
	#partial switch node in symbol.node.derived {
	case ^ast.Range_Stmt:
		append(&written, node.expr)
	case ^ast.Type_Switch_Stmt:
		append(&written, node.expr)
		if tag, is_assignment := node.tag.derived.(^ast.Assign_Stmt); node.tag != nil && is_assignment {
			append(&written, ..tag.rhs)
		}
	case ^ast.Field:
		append(&written, node.type if node.type != nil else node.default_value)
	case ^ast.Value_Decl:
		if node.type != nil {
			append(&written, node.type)
			break
		}
		for value in node.values {
			#partial switch found in value.derived {
			case ^ast.Proc_Lit:
				append(&written, found.type)
			case ^ast.Call_Expr:
				append(&written, found.expr)
			case:
				append(&written, value)
			}
		}
	}
	for expression in written {
		if expression == nil || symbol.file == nil {
			continue
		}
		for _, used in symbols_of(source, expression, symbol.file) {
			if is_uncertain(source, explored, used, depth + 1) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
is_conditional :: proc(source: ^Source, symbol: ^sema.Symbol) -> bool {
	if symbol == nil || symbol.file == nil || symbol.ident == nil {
		return false
	}
	for node in syntax.path_at(symbol.file, symbol.ident.pos.offset) {
		if _, is_when := node.derived.(^ast.When_Stmt); is_when {
			return true
		}
	}
	if symbol.file == source.file {
		return false
	}
	for name in USUAL_TARGETS {
		target := workspace.parse_target(name) or_continue
		if !index.is_active(symbol.file, target) {
			return true
		}
	}
	return false
}
