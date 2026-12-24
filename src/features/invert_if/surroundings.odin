package invert_if

import "core:odin/ast"

@(private)
Tail :: enum {
	None,
	Procedure,
	Loop,
}

@(private)
Surroundings :: struct {
	block:        ^ast.Node,
	statements:   []^ast.Stmt,
	following:    []^ast.Stmt,
	scope:        []^ast.Stmt,
	scope_at:     int,
	is_else_if:   bool,
	chain:        []^ast.Node,
	is_in_when:   bool,
	tail:         Tail,
	loop_label:   string,
	is_in_case:   bool,
	switch_label: string,
	procedure:    ^ast.Proc_Lit,
}

@(private)
surroundings_of :: proc(choice: Choice) -> (around: Surroundings) {
	path := choice.path
	at := len(path) - 1
	for at > 0 {
		parent, is_if := path[at - 1].derived.(^ast.If_Stmt)
		if !is_if || cast(^ast.Node)parent.else_stmt != path[at] {
			break
		}
		at -= 1
		around.is_else_if = true
	}
	around.chain = path[at:len(path) - 1]
	#reverse for node in path[:at] {
		if procedure, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
			around.procedure = procedure
			break
		}
	}
	if at == 0 {
		return
	}
	statements: []^ast.Stmt
	#partial switch parent in path[at - 1].derived {
	case ^ast.Block_Stmt:
		if parent.uses_do {
			return
		}
		statements = statements_of(parent.stmts)
	case ^ast.Case_Clause:
		statements = statements_of(parent.body)
	case:
		return
	}
	for statement, i in statements {
		if cast(^ast.Node)statement == path[at] {
			around.following = statements[i + 1:]
		}
	}
	if !around.is_else_if {
		around.block, around.statements = path[at - 1], statements
		around.scope, around.scope_at = scope_of(path, at - 1, statements)
		around.is_in_when = around.scope_at != at - 1
	}
	walk_to_the_end(&around, path, at)
	return
}

@(private)
statements_after :: proc(path: []^ast.Node, outermost: int) -> []^ast.Stmt {
	after := make([dynamic]^ast.Stmt)
	for at := len(path) - 1; at > outermost; at -= 1 {
		statements: []^ast.Stmt
		#partial switch parent in path[at - 1].derived {
		case ^ast.Block_Stmt:
			statements = parent.stmts
		case ^ast.Case_Clause:
			statements = parent.body
		}
		for statement, i in statements {
			if cast(^ast.Node)statement == path[at] {
				append(&after, ..statements[i + 1:])
			}
		}
	}
	return after[:]
}

@(private)
is_before_an_else :: proc(path: []^ast.Node) -> bool {
	#reverse for node, i in path[:len(path) - 1] {
		child := path[i + 1]
		#partial switch parent in node.derived {
		case ^ast.If_Stmt:
			if child == cast(^ast.Node)parent.body && parent.else_stmt != nil {
				return true
			}
		case ^ast.When_Stmt:
			if child == cast(^ast.Node)parent.body && parent.else_stmt != nil {
				return true
			}
		case ^ast.Block_Stmt:
			if !parent.uses_do {
				return false
			}
		case ^ast.For_Stmt, ^ast.Range_Stmt, ^ast.Unroll_Range_Stmt, ^ast.Defer_Stmt:
		case:
			return false
		}
	}
	return false
}

@(private = "file")
scope_of :: proc(path: []^ast.Node, block: int, statements: []^ast.Stmt) -> ([]^ast.Stmt, int) {
	statements, block := statements, block
	for at := block; at >= 2; at -= 1 {
		if _, is_when := path[at - 1].derived.(^ast.When_Stmt); !is_when {
			break
		}
		outer := at - 2
		for outer > 0 {
			if _, is_chain := path[outer].derived.(^ast.When_Stmt); !is_chain {
				break
			}
			outer -= 1
		}
		#partial switch parent in path[outer].derived {
		case ^ast.Block_Stmt:
			statements, block = statements_of(parent.stmts), outer
		case ^ast.Case_Clause:
			statements, block = statements_of(parent.body), outer
		}
		at = outer + 1
	}
	return statements, block
}

@(private = "file")
walk_to_the_end :: proc(around: ^Surroundings, path: []^ast.Node, start: int) {
	for at := start; at > 0; at -= 1 {
		current := path[at]
		#partial switch parent in path[at - 1].derived {
		case ^ast.Block_Stmt:
			if at < 2 {
				return
			}
			_, is_clause := current.derived.(^ast.Case_Clause)
			if at != start && !is_clause && !is_last(parent.stmts, current) {
				return
			}
			#partial switch owner in path[at - 2].derived {
			case ^ast.Proc_Lit:
				around.tail = .Procedure
				return
			case ^ast.For_Stmt:
				around.tail, around.loop_label = .Loop, label_of(owner.label)
				return
			case ^ast.Range_Stmt:
				around.tail, around.loop_label = .Loop, label_of(owner.label)
				return
			}
		case ^ast.Case_Clause:
			if at != start && !is_last(parent.body, current) {
				return
			}
			if !around.is_in_case && at >= 3 {
				around.is_in_case = true
				around.switch_label = switch_label_of(path[at - 3])
			}
		case ^ast.If_Stmt, ^ast.When_Stmt, ^ast.Switch_Stmt, ^ast.Type_Switch_Stmt:
		case:
			return
		}
	}
}

@(private = "file")
is_last :: proc(statements: []^ast.Stmt, node: ^ast.Node) -> bool {
	found := statements_of(statements)
	return len(found) > 0 && cast(^ast.Node)found[len(found) - 1] == node
}

@(private = "file")
switch_label_of :: proc(statement: ^ast.Node) -> string {
	#partial switch node in statement.derived {
	case ^ast.Switch_Stmt:
		return label_of(node.label)
	case ^ast.Type_Switch_Stmt:
		return label_of(node.label)
	}
	return ""
}

@(private = "file")
label_of :: proc(label: ^ast.Expr) -> string {
	if label == nil {
		return ""
	}
	ident, _ := label.derived.(^ast.Ident)
	return ident.name if ident != nil else ""
}

@(private)
has_results :: proc(procedure: ^ast.Proc_Lit) -> bool {
	return procedure != nil && procedure.type != nil && procedure.type.results != nil && len(procedure.type.results.list) > 0
}

@(private)
is_diverging :: proc(procedure: ^ast.Proc_Lit) -> bool {
	return procedure != nil && procedure.type != nil && procedure.type.diverging
}

@(private)
is_jump :: proc(statement: ^ast.Stmt) -> bool {
	#partial switch node in statement.derived {
	case ^ast.Return_Stmt:
		return true
	case ^ast.Branch_Stmt:
		return node.tok.kind == .Break || node.tok.kind == .Continue
	}
	return false
}

@(private)
falls_off :: proc(jump: ^ast.Stmt, around: Surroundings) -> bool {
	#partial switch node in jump.derived {
	case ^ast.Branch_Stmt:
		label := label_of(node.label)
		#partial switch node.tok.kind {
		case .Continue:
			return around.tail == .Loop && (node.label == nil || label == around.loop_label)
		case .Break:
			return around.is_in_case && (node.label == nil || label == around.switch_label)
		}
	case ^ast.Return_Stmt:
		return around.tail == .Procedure && len(node.results) == 0 && !has_results(around.procedure) && !is_diverging(around.procedure)
	}
	return false
}
