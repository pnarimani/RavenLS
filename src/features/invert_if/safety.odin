package invert_if

import "../../sema"
import "core:odin/ast"

@(private)
Declared :: struct {
	name:        string,
	offset:      int,
	is_constant: bool,
	is_itself:   bool,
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
		for name, i in node.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name != "_" {
				is_itself := len(node.values) == len(node.names) && is_name(node.values[i], ident.name)
				append(&changes.names, Declared{ident.name, ident.pos.offset, !node.is_mutable, is_itself})
			}
		}
	case ^ast.Using_Stmt:
		changes.uses = true
	case ^ast.Foreign_Block_Decl:
		if block, is_block := node.body.derived.(^ast.Block_Stmt); is_block {
			for inner in block.stmts {
				collect_changes(inner, changes)
			}
		}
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
is_name :: proc(expression: ^ast.Expr, name: string) -> bool {
	ident, is_ident := ast.unparen_expr(expression).derived.(^ast.Ident)
	return is_ident && ident.name == name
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
mention :: proc(source: ^Source, mentions: ^Mentions, node: ^ast.Node, skipped: ^ast.Node = nil) {
	Search :: struct {
		source:   ^Source,
		mentions: ^Mentions,
		skipped:  ^ast.Node,
	}
	search := Search{source, mentions, skipped}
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
			case ^ast.Call_Expr:
				ast.walk(visitor, found.expr)
				walk_values(visitor, found.args)
				return nil
			case ^ast.Comp_Lit:
				if is_struct_literal(search.source, found) {
					if found.type != nil {
						ast.walk(visitor, found.type)
					}
					walk_values(visitor, found.elems)
					return nil
				}
			}
			return visitor
		},
	}
	ast.walk(&visitor, node)
}

@(private = "file")
walk_values :: proc(visitor: ^ast.Visitor, expressions: []^ast.Expr) {
	for expression in expressions {
		pair, is_pair := expression.derived.(^ast.Field_Value)
		ast.walk(visitor, pair.value if is_pair else expression)
	}
}

@(private = "file")
is_struct_literal :: proc(source: ^Source, literal: ^ast.Comp_Lit) -> bool {
	if !source.is_built {
		return false
	}
	base := sema.base_type(sema.type_between(source.session, source.file, literal.pos.offset, literal.end.offset))
	if base == nil {
		return false
	}
	_, is_struct := base.variant.(sema.Struct)
	return is_struct
}

@(private)
mentioned_in :: proc(source: ^Source, statements: []^ast.Stmt, except: ^ast.Node = nil) -> (mentions: Mentions) {
	for statement in statements {
		mention(source, &mentions, statement, except)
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
		return is_constant_value(node.expr)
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
	if has_named_results(procedure) {
		return true
	}
	for result in returned.results {
		if !is_constant_value(result) {
			return true
		}
	}
	return false
}

@(private = "file")
has_named_results :: proc(procedure: ^ast.Proc_Lit) -> bool {
	if !has_results(procedure) {
		return false
	}
	for field in procedure.type.results.list {
		for name in field.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name != "_" {
				return true
			}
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
declares :: proc(statements: []^ast.Stmt, name: string) -> bool {
	Search :: struct {
		name:     string,
		is_found: bool,
	}
	search := Search{name = name}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			search := (^Search)(visitor.data)
			declared: []^ast.Expr
			#partial switch found in node.derived {
			case ^ast.Value_Decl:
				declared = found.names
			case ^ast.Range_Stmt:
				declared = found.vals
			case ^ast.Type_Switch_Stmt:
				if tag, is_assignment := found.tag.derived.(^ast.Assign_Stmt); found.tag != nil && is_assignment {
					declared = tag.lhs
				}
			case ^ast.Proc_Lit:
				return nil
			}
			for expression in declared {
				target := expression
				if unary, is_unary := expression.derived.(^ast.Unary_Expr); is_unary {
					target = unary.expr
				}
				if ident, is_ident := target.derived.(^ast.Ident); is_ident && ident.name == search.name {
					search.is_found = true
				}
			}
			return visitor
		},
	}
	for statement in statements {
		ast.walk(&visitor, statement)
	}
	return search.is_found
}

@(private)
ends_in_open_branch :: proc(statement: ^ast.Stmt) -> bool {
	if statement == nil {
		return false
	}
	#partial switch node in statement.derived {
	case ^ast.If_Stmt:
		return node.else_stmt == nil || ends_in_open_branch(node.else_stmt)
	case ^ast.When_Stmt:
		return node.else_stmt == nil || ends_in_open_branch(node.else_stmt)
	case ^ast.Block_Stmt:
		return node.uses_do && len(node.stmts) > 0 && ends_in_open_branch(node.stmts[len(node.stmts) - 1])
	case ^ast.For_Stmt:
		return ends_in_open_branch(node.body)
	case ^ast.Range_Stmt:
		return ends_in_open_branch(node.body)
	case ^ast.Unroll_Range_Stmt:
		return ends_in_open_branch(node.body)
	case ^ast.Defer_Stmt:
		return ends_in_open_branch(node.stmt)
	}
	return false
}

@(private)
never_continues :: proc(source: ^Source, statement: ^ast.Stmt) -> bool {
	if statement == nil {
		return false
	}
	#partial switch node in statement.derived {
	case ^ast.Return_Stmt, ^ast.Branch_Stmt:
		return true
	case ^ast.Expr_Stmt:
		call, is_call := node.expr.derived.(^ast.Call_Expr)
		return is_call && never_returns(source, call)
	case ^ast.Block_Stmt:
		statements := statements_of(node.stmts)
		return node.label == nil && len(statements) > 0 && never_continues(source, statements[len(statements) - 1])
	case ^ast.If_Stmt:
		return node.label == nil && never_continues(source, node.body) && never_continues(source, node.else_stmt)
	case ^ast.When_Stmt:
		return never_continues(source, node.body) && never_continues(source, node.else_stmt)
	case ^ast.Switch_Stmt:
		return node.label == nil && no_case_continues(source, node.body)
	case ^ast.Type_Switch_Stmt:
		return node.label == nil && no_case_continues(source, node.body)
	}
	return false
}

@(private = "file")
never_returns :: proc(source: ^Source, call: ^ast.Call_Expr) -> bool {
	for symbol := callee_symbol(source, call); symbol != nil; symbol = symbol.alias {
		if symbol.kind == .Builtin && (symbol.builtin == .Unreachable || symbol.name == "trap") {
			return true
		}
	}
	type := sema.type_between(source.session, source.file, call.expr.pos.offset, call.expr.end.offset)
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	signature, is_procedure := base.variant.(sema.Procedure)
	return is_procedure && signature.is_diverging
}

@(private = "file")
no_case_continues :: proc(source: ^Source, body: ^ast.Stmt) -> bool {
	block, is_block := body.derived.(^ast.Block_Stmt)
	if !is_block || has_break(body) {
		return false
	}
	has_default := false
	for statement in block.stmts {
		clause := statement.derived.(^ast.Case_Clause) or_return
		statements := statements_of(clause.body)
		if len(statements) == 0 || !never_continues(source, statements[len(statements) - 1]) {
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
			#partial switch branch in node.derived {
			case ^ast.Branch_Stmt:
				(^bool)(visitor.data)^ ||= branch.tok.kind == .Break
			case ^ast.Or_Branch_Expr:
				(^bool)(visitor.data)^ ||= branch.token.kind == .Or_Break
			}
			return visitor
		},
	}
	ast.walk(&visitor, node)
	return found
}
