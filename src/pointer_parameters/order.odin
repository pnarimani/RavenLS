package pointer_parameters

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:slice"

@(private)
Verdict :: struct {
	is_still:    bool,
	separate:    u64,
	reads_first: bool,
	writes:      bool,
}

@(private = "file")
State :: struct {
	disturbed: bool,
	written:   u64,
}

@(private = "file")
Flow :: struct {
	body:      ^Body,
	uses:      []int,
	everything: Effect,
	state:     State,
	separate:  u64,
	is_broken: bool,
}

@(private)
judge_body :: proc(body: ^Body, uses: []int) -> Verdict {
	flow := Flow {
		body       = body,
		uses       = uses,
		everything = effects_in(body, body.block),
	}
	statement(&flow, body.block)
	return {
		is_still    = !flow.is_broken,
		separate    = flow.separate,
		reads_first = reads_first(body, uses, body.block),
		writes      = has_effect(flow.everything) || calls_before(body, body.block, max(int)),
	}
}

@(private = "file")
statements :: proc(flow: ^Flow, list: []^ast.Stmt) {
	for item in list {
		statement(flow, item)
	}
}

@(private = "file")
union_of :: proc(first, second: State) -> State {
	return {first.disturbed || second.disturbed, first.written | second.written}
}

@(private = "file")
happen :: proc(flow: ^Flow, effect: Effect) {
	flow.state.disturbed ||= effect.disturbs
	flow.state.written |= effect.stores | effect.grows
}

@(private = "file")
read :: proc(flow: ^Flow) {
	flow.is_broken ||= flow.state.disturbed
	flow.separate |= flow.state.written
}

@(private = "file")
evaluate :: proc(flow: ^Flow, expressions: ..^ast.Expr) {
	nodes := make([dynamic]^ast.Node, 0, len(expressions))
	for expression in expressions {
		if expression != nil {
			append(&nodes, expression)
		}
	}
	reads, effect := siblings(flow, nodes[:])
	if reads {
		read(flow)
	}
	happen(flow, effect)
}

@(private = "file")
siblings :: proc(flow: ^Flow, nodes: []^ast.Node) -> (reads: bool, effect: Effect) {
	readers, changers, both := 0, 0, 0
	separate: u64
	for node in nodes {
		child_reads, child_effect := operand(flow, node)
		is_changing := has_effect(child_effect)
		readers += int(child_reads)
		changers += int(is_changing)
		both += int(child_reads && is_changing)
		separate |= child_effect.stores | child_effect.grows
		reads ||= child_reads
		effect = combine(effect, child_effect)
	}
	is_crossed := changers > 0 && readers > 0 && !(changers == 1 && readers == 1 && both == 1)
	if is_crossed {
		flow.is_broken ||= effect.disturbs
		flow.separate |= separate
	}
	return
}

@(private = "file")
in_order :: proc(flow: ^Flow, first: ^ast.Node, later: ..^ast.Node) -> (reads: bool, effect: Effect) {
	reads, effect = operand(flow, first)
	later_reads, later_effect := siblings(flow, later)
	if later_reads {
		flow.is_broken ||= effect.disturbs
		flow.separate |= effect.stores | effect.grows
	}
	return reads || later_reads, combine(effect, later_effect)
}

@(private = "file")
operand :: proc(flow: ^Flow, node: ^ast.Node) -> (reads: bool, effect: Effect) {
	if node == nil {
		return
	}
	#partial switch value in node.derived {
	case ^ast.Ident:
		_, reads = slice.binary_search(flow.uses, value.pos.offset)
		return
	case ^ast.Proc_Lit:
		return
	case ^ast.Binary_Expr:
		return in_order(flow, value.left, value.right)
	case ^ast.Or_Else_Expr:
		return in_order(flow, value.x, value.y)
	case ^ast.Ternary_If_Expr:
		return in_order(flow, value.cond, value.x, value.y)
	case ^ast.Ternary_When_Expr:
		return in_order(flow, value.cond, value.x, value.y)
	}
	reads, effect = siblings(flow, children_of(flow.body, node))
	return reads, combine(effect, effect_of(flow.body, node))
}

@(private)
children_of :: proc(body: ^Body, node: ^ast.Node) -> []^ast.Node {
	Children :: struct {
		node:  ^ast.Node,
		found: [dynamic]^ast.Node,
	}
	children := Children{node, make([dynamic]^ast.Node)}
	visitor := ast.Visitor {
		data = &children,
		visit = proc(visitor: ^ast.Visitor, child: ^ast.Node) -> ^ast.Visitor {
			children := (^Children)(visitor.data)
			if child == nil {
				return nil
			}
			if child == children.node {
				return visitor
			}
			append(&children.found, child)
			return nil
		},
	}
	syntax.walk_with_bodies(&visitor, body.file, node, sema.bodies_in(body.session, body.file))
	return children.found[:]
}

@(private = "file")
statement :: proc(flow: ^Flow, node: ^ast.Stmt) {
	if node == nil {
		return
	}
	#partial switch value in node.derived {
	case ^ast.Block_Stmt:
		statements(flow, value.stmts)
	case ^ast.Expr_Stmt:
		evaluate(flow, value.expr)
	case ^ast.Assign_Stmt:
		sides := make([dynamic]^ast.Expr)
		append(&sides, ..value.lhs)
		append(&sides, ..value.rhs)
		evaluate(flow, ..sides[:])
		happen(flow, effect_of(flow.body, value))
	case ^ast.Value_Decl:
		evaluate(flow, ..value.values)
	case ^ast.Return_Stmt:
		evaluate(flow, ..value.results)
		flow.state = {}
	case ^ast.If_Stmt:
		statement(flow, value.init)
		evaluate(flow, value.cond)
		branches(flow, value.body, value.else_stmt)
	case ^ast.When_Stmt:
		evaluate(flow, value.cond)
		branches(flow, value.body, value.else_stmt)
	case ^ast.For_Stmt:
		statement(flow, value.init)
		loop(flow, value.cond, value.body, value.post)
	case ^ast.Range_Stmt:
		iterate(flow, value, value.expr, value.body)
	case ^ast.Switch_Stmt:
		statement(flow, value.init)
		evaluate(flow, value.cond)
		clauses(flow, value.body)
	case ^ast.Type_Switch_Stmt:
		if tag, is_assignment := value.tag.derived.(^ast.Assign_Stmt); is_assignment && len(tag.rhs) > 0 {
			reads, _ := operand(flow, tag.rhs[0])
			evaluate(flow, tag.rhs[0])
			change_under(flow, reads, value)
		}
		happen(flow, effect_of(flow.body, value))
		clauses(flow, value.body)
	case ^ast.Defer_Stmt:
		later := effects_in(flow.body, value.stmt)
		before := flow.state
		happen(flow, flow.everything)
		statement(flow, value.stmt)
		flow.state = before
		happen(flow, later)
	case:
		reads, effect := siblings(flow, children_of(flow.body, node))
		if reads {
			read(flow)
		}
		happen(flow, combine(effect, effect_of(flow.body, node)))
	}
}

@(private = "file")
branches :: proc(flow: ^Flow, body, other: ^ast.Stmt) {
	before := flow.state
	statement(flow, body)
	after := flow.state
	flow.state = before
	statement(flow, other)
	flow.state = union_of(after, flow.state)
}

@(private = "file")
loop :: proc(flow: ^Flow, condition: ^ast.Expr, body, post: ^ast.Stmt) {
	for _ in 0 ..< 3 {
		before := flow.state
		evaluate(flow, condition)
		statement(flow, body)
		statement(flow, post)
		flow.state = union_of(before, flow.state)
		if flow.state == before {
			return
		}
	}
}

@(private = "file")
change_under :: proc(flow: ^Flow, reads: bool, node: ^ast.Node) {
	if !reads {
		return
	}
	effect := effects_in(flow.body, node)
	flow.is_broken ||= effect.disturbs
	flow.separate |= effect.stores | effect.grows
}

@(private = "file")
iterate :: proc(flow: ^Flow, range_: ^ast.Node, ranged: ^ast.Expr, body: ^ast.Stmt) {
	reads, _ := operand(flow, ranged)
	evaluate(flow, ranged)
	happen(flow, effect_of(flow.body, range_))
	change_under(flow, reads, range_)
	loop(flow, nil, body, nil)
}

@(private = "file")
clauses :: proc(flow: ^Flow, body: ^ast.Stmt) {
	if body == nil {
		return
	}
	block, is_block := body.derived.(^ast.Block_Stmt)
	if !is_block {
		return
	}
	for item in block.stmts {
		clause := item.derived.(^ast.Case_Clause) or_continue
		evaluate(flow, ..clause.list)
	}
	entry := flow.state
	after, fallen := entry, State{}
	for item in block.stmts {
		clause := item.derived.(^ast.Case_Clause) or_continue
		flow.state = union_of(entry, fallen)
		statements(flow, clause.body)
		fallen = flow.state
		after = union_of(after, flow.state)
	}
	flow.state = after
}

@(private = "file")
reads_first :: proc(body: ^Body, uses: []int, block: ^ast.Stmt) -> bool {
	if block == nil {
		return false
	}
	whole, is_block := block.derived.(^ast.Block_Stmt)
	if !is_block {
		return false
	}
	for item in whole.stmts {
		#partial switch value in item.derived {
		case ^ast.Return_Stmt:
			return loads_at_once(body, uses, ..value.results)
		case ^ast.Expr_Stmt:
			return loads_at_once(body, uses, value.expr)
		case ^ast.Value_Decl:
			if loads_at_once(body, uses, ..value.values) {
				return true
			}
			if has_effect(effects_in(body, value)) {
				return false
			}
		case ^ast.Assign_Stmt:
			if loads_at_once(body, uses, ..value.rhs) || loads_at_once(body, uses, ..value.lhs) {
				return true
			}
			if has_effect(effects_in(body, value)) {
				return false
			}
			for target in value.lhs {
				if _, hops := place_of(body, target); hops != 0 {
					return false
				}
			}
		case ^ast.If_Stmt:
			return value.init == nil && loads_at_once(body, uses, value.cond)
		case ^ast.Switch_Stmt:
			return value.init == nil && loads_at_once(body, uses, value.cond)
		case ^ast.For_Stmt:
			return value.init == nil && loads_at_once(body, uses, value.cond)
		case ^ast.Range_Stmt:
			return loads_at_once(body, uses, value.expr)
		case:
			return false
		}
	}
	return false
}

@(private = "file")
loads_at_once :: proc(body: ^Body, uses: []int, expressions: ..^ast.Expr) -> bool {
	for expression in expressions {
		load := first_load(body, uses, expression)
		if load < 0 {
			continue
		}
		is_late := false
		for earlier in expressions {
			is_late ||= calls_before(body, earlier, load)
		}
		return !is_late
	}
	return false
}

@(private = "file")
first_load :: proc(body: ^Body, uses: []int, node: ^ast.Node, is_loaded := false) -> int {
	if node == nil {
		return -1
	}
	#partial switch value in node.derived {
	case ^ast.Ident:
		_, is_use := slice.binary_search(uses, value.pos.offset)
		return value.pos.offset if is_use && is_loaded else -1
	case ^ast.Paren_Expr:
		return first_load(body, uses, value.expr, is_loaded)
	case ^ast.Selector_Expr:
		return first_load(body, uses, value.expr, true)
	case ^ast.Deref_Expr:
		return first_load(body, uses, value.expr, true)
	case ^ast.Index_Expr:
		if found := first_load(body, uses, value.expr, true); found >= 0 {
			return found
		}
		return first_load(body, uses, value.index)
	case ^ast.Binary_Expr:
		if found := first_load(body, uses, value.left); found >= 0 || value.op.kind == .Cmp_And || value.op.kind == .Cmp_Or {
			return found
		}
		return first_load(body, uses, value.right)
	case ^ast.Or_Else_Expr:
		return first_load(body, uses, value.x)
	case ^ast.Ternary_If_Expr:
		return first_load(body, uses, value.cond)
	case ^ast.Ternary_When_Expr, ^ast.Proc_Lit:
		return -1
	case ^ast.Call_Expr:
		if callee, is_named := value.expr.derived.(^ast.Ident); is_named && (callee.name == "len" || callee.name == "cap" || callee.name == "assert") {
			return -1
		}
	}
	for child in children_of(body, node) {
		if found := first_load(body, uses, child); found >= 0 {
			return found
		}
	}
	return -1
}

@(private = "file")
calls_before :: proc(body: ^Body, node: ^ast.Node, offset: int) -> bool {
	if node == nil || node.pos.offset >= offset {
		return false
	}
	if call, is_call := node.derived.(^ast.Call_Expr); is_call && node.end.offset <= offset {
		callee, is_named := call.expr.derived.(^ast.Ident)
		if !is_named || callee.name != "len" && callee.name != "cap" {
			return true
		}
	}
	for child in children_of(body, node) {
		if calls_before(body, child, offset) {
			return true
		}
	}
	return false
}
