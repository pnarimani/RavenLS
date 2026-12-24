package invert_if

import "../../request"
import "../../sema"
import "core:fmt"
import "core:odin/ast"

@(private)
Declared :: struct {
	name:        string,
	offset:      int,
	is_constant: bool,
}

@(private)
Scope_Changes :: struct {
	names:        [dynamic]Declared,
	uses:         bool,
	defers:       bool,
	sets_context: bool,
}

@(private)
changes_of :: proc(statements: []^ast.Stmt) -> (changes: Scope_Changes) {
	for statement in statements {
		collect_changes(statement, &changes)
	}
	return
}

@(private = "file")
collect_changes :: proc(statement: ^ast.Stmt, changes: ^Scope_Changes) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Value_Decl:
		changes.uses ||= node.is_using
		for name in node.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name != "_" {
				append(&changes.names, Declared{ident.name, ident.pos.offset, !node.is_mutable})
			}
		}
	case ^ast.Using_Stmt:
		changes.uses = true
	case ^ast.Defer_Stmt:
		changes.defers = true
	case ^ast.Assign_Stmt:
		for target in node.lhs {
			changes.sets_context ||= is_context(target)
		}
	case ^ast.When_Stmt:
		for branch in ([]^ast.Stmt{node.body, node.else_stmt}) {
			if branch == nil {
				continue
			}
			if block, is_block := branch.derived.(^ast.Block_Stmt); is_block {
				for inner in block.stmts {
					collect_changes(inner, changes)
				}
			} else {
				collect_changes(branch, changes)
			}
		}
	}
}

@(private = "file")
is_context :: proc(target: ^ast.Expr) -> bool {
	current := target
	for current != nil {
		#partial switch node in current.derived {
		case ^ast.Implicit:
			return node.tok.kind == .Context
		case ^ast.Selector_Expr:
			current = node.expr
		case ^ast.Index_Expr:
			current = node.expr
		case ^ast.Deref_Expr:
			current = node.expr
		case ^ast.Paren_Expr:
			current = node.expr
		case:
			return false
		}
	}
	return false
}

@(private)
Mentions :: map[string]int

@(private)
mention :: proc(mentions: ^Mentions, node: ^ast.Node, skipped: ^ast.Node = nil) {
	Search :: struct {
		mentions: ^Mentions,
		skipped:  ^ast.Node,
	}
	search := Search{mentions, skipped}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil || node == search.skipped {
				return nil
			}
			mentions := search.mentions
			#partial switch found in node.derived {
			case ^ast.Ident:
				if found.name not_in mentions || found.pos.offset < mentions[found.name] {
					mentions[found.name] = found.pos.offset
				}
			case ^ast.Selector_Expr:
				ast.walk(visitor, found.expr)
				return nil
			case ^ast.Implicit_Selector_Expr:
				return nil
			}
			return visitor
		},
	}
	ast.walk(&visitor, node)
}

@(private)
mentioned_in :: proc(statements: []^ast.Stmt, except: ^ast.Node = nil) -> (mentions: Mentions) {
	for statement in statements {
		mention(&mentions, statement, except)
	}
	return
}

@(private)
is_constant_value :: proc(expression: ^ast.Expr) -> bool {
	#partial switch node in expression.derived {
	case ^ast.Basic_Lit, ^ast.Implicit_Selector_Expr:
		return true
	case ^ast.Ident:
		return node.name == "nil" || node.name == "true" || node.name == "false"
	case ^ast.Unary_Expr:
		return node.op.kind == .Sub && is_constant_value(node.expr)
	}
	return false
}

@(private)
reads_values :: proc(jump: ^ast.Stmt, procedure: ^ast.Proc_Lit) -> bool {
	returned, is_return := jump.derived.(^ast.Return_Stmt)
	if !is_return {
		return false
	}
	if len(returned.results) == 0 {
		return has_results(procedure)
	}
	for result in returned.results {
		if !is_constant_value(result) {
			return true
		}
	}
	return false
}

@(private)
reads_context :: proc(jump: ^ast.Stmt) -> bool {
	returned, is_return := jump.derived.(^ast.Return_Stmt)
	if !is_return {
		return false
	}
	for result in returned.results {
		if !is_constant_value(result) && !is_plain_name(result) {
			return true
		}
	}
	return false
}

@(private = "file")
is_plain_name :: proc(expression: ^ast.Expr) -> bool {
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return true
	case ^ast.Selector_Expr:
		return is_plain_name(node.expr)
	}
	return false
}

@(private)
Calls :: struct {
	ctx:   ^request.Context,
	root:  ^ast.Node,
	found: [dynamic]^ast.Call_Expr,
}

@(private = "file")
collect_calls :: proc(calls: ^Calls, node: ^ast.Node) {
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
				append(&(^Calls)(visitor.data).found, found)
			}
			return visitor
		},
	}
	ast.walk(&visitor, node)
}

@(private = "file")
callee_of :: proc(call: ^ast.Call_Expr) -> ^ast.Ident {
	#partial switch node in ast.unparen_expr(call.expr).derived {
	case ^ast.Ident:
		return node
	case ^ast.Selector_Expr:
		return node.field
	}
	return nil
}

@(private = "file", rodata)
DEFERRED := []string{"deferred_none", "deferred_in", "deferred_out", "deferred_in_out", "deferred_in_by_ptr", "deferred_out_by_ptr", "deferred_in_out_by_ptr"}

@(private)
deferred_call_in :: proc(ctx: ^request.Context, root: ^ast.Node, nodes: []^ast.Node) -> (name: string, found: bool) {
	calls := Calls {
		ctx  = ctx,
		root = root,
	}
	for node in nodes {
		if node != nil {
			collect_calls(&calls, node)
		}
	}
	if len(calls.found) == 0 {
		return
	}
	names := sema.names_of_declaration(&ctx.resolver, ctx.file, root) or_return
	symbols := make(map[int]^sema.Symbol)
	for written in names {
		symbols[written.name.pos.offset] = written.symbol
	}
	for call in calls.found {
		callee := callee_of(call)
		if callee == nil {
			continue
		}
		symbol := symbols[callee.pos.offset]
		if symbol != nil && symbol.kind == .Group {
			chosen := sema.call_at(&ctx.resolver, ctx.file, call.open.offset + 1)
			symbol = chosen.candidates[0].symbol if len(chosen.candidates) > 0 else nil
		}
		if symbol == nil {
			continue
		}
		for attribute in DEFERRED {
			if _, is_set := sema.attribute_of(symbol, attribute); is_set {
				return fmt.aprintf("%s", callee.name), true
			}
		}
	}
	return
}

@(private)
never_continues :: proc(ctx: ^request.Context, statement: ^ast.Stmt) -> bool {
	if statement == nil {
		return false
	}
	#partial switch node in statement.derived {
	case ^ast.Return_Stmt, ^ast.Branch_Stmt:
		return true
	case ^ast.Expr_Stmt:
		call, is_call := node.expr.derived.(^ast.Call_Expr)
		if !is_call {
			return false
		}
		type := sema.type_between(&ctx.resolver, ctx.file, call.expr.pos.offset, call.expr.end.offset)
		base := sema.base_type(type)
		if base == nil {
			return false
		}
		signature, is_procedure := base.variant.(sema.Procedure)
		return is_procedure && signature.is_diverging
	case ^ast.Block_Stmt:
		statements := statements_of(node.stmts)
		return node.label == nil && len(statements) > 0 && never_continues(ctx, statements[len(statements) - 1])
	case ^ast.If_Stmt:
		return node.label == nil && never_continues(ctx, node.body) && never_continues(ctx, node.else_stmt)
	case ^ast.When_Stmt:
		return never_continues(ctx, node.body) && never_continues(ctx, node.else_stmt)
	case ^ast.Switch_Stmt:
		return node.label == nil && no_case_continues(ctx, node.body)
	case ^ast.Type_Switch_Stmt:
		return node.label == nil && no_case_continues(ctx, node.body)
	}
	return false
}

@(private = "file")
no_case_continues :: proc(ctx: ^request.Context, body: ^ast.Stmt) -> bool {
	block, is_block := body.derived.(^ast.Block_Stmt)
	if !is_block || has_break(body) {
		return false
	}
	has_default := false
	for statement in block.stmts {
		clause := statement.derived.(^ast.Case_Clause) or_return
		statements := statements_of(clause.body)
		if len(statements) == 0 || !never_continues(ctx, statements[len(statements) - 1]) {
			return false
		}
		has_default ||= len(clause.list) == 0
	}
	return has_default
}

@(private = "file")
has_break :: proc(node: ^ast.Node) -> bool {
	found := false
	visitor := ast.Visitor {
		data = &found,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if branch, is_branch := node.derived.(^ast.Branch_Stmt); is_branch && branch.tok.kind == .Break {
				(^bool)(visitor.data)^ = true
			}
			return visitor
		},
	}
	ast.walk(&visitor, node)
	return found
}
