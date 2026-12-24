package refactor

import "core:fmt"
import "core:odin/ast"

order_changes :: proc(found: ^Scan, effects: Effects, path: []^ast.Node, from: int) -> Reason {
	for i in from ..< len(path) - 1 {
		for part in evaluated_before(path[i], path[i + 1]) {
			earlier := effects_of(found, part)
			if reason := swapped(found, effects, earlier); reason != nil {
				return reason
			}
		}
		assignment := path[i].derived.(^ast.Assign_Stmt) or_continue
		for target in assignment.lhs {
			if cast(^ast.Node)target == path[i + 1] {
				break
			}
			if reason := swapped(found, effects, address_effects(found, target)); reason != nil {
				return reason
			}
		}
	}
	return nil
}

@(private = "file")
swapped :: proc(found: ^Scan, moved, earlier: Effects) -> Reason {
	if earlier.calls != "" && (moved.calls != "" || moved.can_panic || may_be_changed(found, moved)) {
		return fmt.aprintf("'%s' is called before it, and would be called after", earlier.calls)
	}
	if moved.calls != "" && may_be_changed(found, earlier) {
		return fmt.aprintf("'%s' may change what is read before it", moved.calls)
	}
	return nil
}

@(private = "file")
evaluated_before :: proc(parent, child: ^ast.Node) -> []^ast.Node {
	Parts :: struct {
		parent, child: ^ast.Node,
		list:          [dynamic]^ast.Node,
	}
	parts := Parts{parent, child, make([dynamic]^ast.Node, context.temp_allocator)}
	#partial switch node in parent.derived {
	case ^ast.Ternary_If_Expr:
		if child != cast(^ast.Node)node.cond {
			append(&parts.list, node.cond)
		}
		return parts.list[:]
	case ^ast.Assign_Stmt:
		for value in node.rhs {
			if value.end.offset <= child.pos.offset {
				append(&parts.list, value)
			}
		}
		return parts.list[:]
	case ^ast.Value_Decl:
		for value in node.values {
			if value.end.offset <= child.pos.offset {
				append(&parts.list, value)
			}
		}
		return parts.list[:]
	case ^ast.Range_Stmt, ^ast.Block_Stmt, ^ast.Case_Clause:
		return nil
	}
	visitor := ast.Visitor {
		data = &parts,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			parts := (^Parts)(visitor.data)
			if node == parts.parent {
				return visitor
			}
			if node.end.offset <= parts.child.pos.offset {
				append(&parts.list, node)
			}
			return nil
		},
	}
	ast.walk(&visitor, parent)
	return parts.list[:]
}
