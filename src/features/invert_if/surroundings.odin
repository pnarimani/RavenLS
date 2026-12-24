package invert_if

import "../../request"
import "../../syntax"
import "core:odin/ast"

@(private)
Tail :: enum {
	None,
	Procedure,
	Loop,
}

@(private)
Surroundings :: struct {
	block:      ^ast.Node,
	statements: []^ast.Stmt,
	following:  []^ast.Stmt,
	scope:      []^ast.Stmt,
	scope_at:   int,
	is_else_if: bool,
	tail:       Tail,
	procedure:  ^ast.Proc_Lit,
	loop_label: string,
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
	}
	around.tail, around.loop_label = tail_of(path, at)
	return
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
tail_of :: proc(path: []^ast.Node, start: int) -> (tail: Tail, label: string) {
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
				return .Procedure, ""
			case ^ast.For_Stmt:
				return .Loop, label_of(owner.label)
			case ^ast.Range_Stmt:
				return .Loop, label_of(owner.label)
			case ^ast.Unroll_Range_Stmt, ^ast.Defer_Stmt:
				return
			}
		case ^ast.Case_Clause:
			if at != start && !is_last(parent.body, current) {
				return
			}
		case ^ast.If_Stmt, ^ast.When_Stmt, ^ast.Switch_Stmt, ^ast.Type_Switch_Stmt:
		case:
			return
		}
	}
	return
}

@(private = "file")
is_last :: proc(statements: []^ast.Stmt, node: ^ast.Node) -> bool {
	found := statements_of(statements)
	return len(found) > 0 && cast(^ast.Node)found[len(found) - 1] == node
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
source_of :: proc(ctx: ^request.Context, node: ^ast.Node) -> string {
	return ctx.file.text[node.pos.offset:syntax.last_offset(node)]
}
