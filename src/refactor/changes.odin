package refactor

import "../sema"
import "../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Change_Kind :: enum u8 {
	Variable,
	Memory,
	Call,
}

@(private)
First_Change :: struct {
	key:    Change_Key,
	at:     int,
	reason: string,
}

@(private)
Change_Key :: struct {
	reads:          rawptr,
	count, from:    int,
	reads_memory:   bool,
	reads_anything: bool,
}

@(private)
Change :: struct {
	at:            int,
	kind:          Change_Kind,
	target:        sema.Target,
	name:          string,
	is_assignment: bool,
}

changes_between :: proc(found: ^Scan, effects: Effects, from, to: int) -> (reason: string) {
	key := Change_Key{raw_data(effects.reads), len(effects.reads), from, effects.reads_memory, effects.reads_anything}
	if found.first_change.key != key {
		found.first_change = first_change(found, effects, from)
		found.first_change.key = key
	}
	return found.first_change.reason if found.first_change.at <= to else ""
}

@(private = "file")
first_change :: proc(found: ^Scan, effects: Effects, from: int) -> First_Change {
	start, _ := slice.binary_search_by(found.changes[:], from, proc(change: Change, from: int) -> slice.Ordering {
		return .Greater if change.at > from else .Less
	})
	is_exposed := may_be_changed(found, effects)
	for change in found.changes[start:] {
		if change.kind == .Variable {
			for read in effects.reads {
				if read.target == change.target {
					return {at = change.at, reason = fmt.aprintf("'%s' is changed in between", read.name)}
				}
			}
			if effects.reads_anything {
				return {at = change.at, reason = fmt.aprintf("'%s' is changed in between", change.name)}
			}
			if change.is_assignment && is_exposed && found.escaped[change.target.offset] {
				return {at = change.at, reason = fmt.aprintf("the assignment to '%s' may change what is read", change.name)}
			}
			continue
		}
		if is_exposed {
			if change.kind == .Call {
				return {at = change.at, reason = fmt.aprintf("'%s' is called in between and may change what is read", change.name)}
			}
			return {at = change.at, reason = fmt.aprintf("the assignment to '%s' may change what is read", change.name)}
		}
	}
	return {at = max(int)}
}

changes_before_use :: proc(found: ^Scan, effects: Effects, from: int, path: []^ast.Node) -> (reason: string) {
	use := path[len(path) - 1]
	if reason = changes_between(found, effects, from, use.pos.offset); reason != "" {
		return
	}
	for node, i in path[:len(path) - 1] {
		child := path[i + 1]
		if ternary, is_ternary := node.derived.(^ast.Ternary_If_Expr); is_ternary && child == cast(^ast.Node)ternary.x {
			if reason = changes_between(found, effects, from, ternary.cond.end.offset); reason != "" {
				return
			}
		}
		start, end := syntax.extent_of(node)
		if loop, is_loop := node.derived.(^ast.For_Stmt); is_loop && child != cast(^ast.Node)loop.init {
			declares := loop.init != nil && loop.init.pos.offset < from && from <= loop.init.end.offset
			if start > from || declares {
				if reason = changes_between(found, effects, max(start, from), end); reason != "" {
					return
				}
			}
		}
		if start <= from {
			continue
		}
		#partial switch statement in node.derived {
		case ^ast.Range_Stmt:
			if child != cast(^ast.Node)statement.expr || is_read_again(found, statement.expr, path[i + 1:]) {
				reason = changes_between(found, effects, start, end)
			}
		case ^ast.Defer_Stmt:
			if i > 0 {
				_, scope_end := syntax.extent_of(path[i - 1])
				reason = changes_between(found, effects, from, scope_end)
			}
		}
		if reason != "" {
			return
		}
	}
	return ""
}

@(private = "file")
is_read_again :: proc(found: ^Scan, subject: ^ast.Expr, path: []^ast.Node) -> bool {
	if len(path) == 0 || path[0] != cast(^ast.Node)subject {
		return false
	}
	if bounds, is_range := subject.derived.(^ast.Binary_Expr); is_range && is_range_operator(bounds.op.kind) {
		return len(path) > 1 && path[1] == cast(^ast.Node)bounds.right
	}
	for i := len(path) - 1; i > 0; i -= 1 {
		if sema.holding_of(found.session, found.file, path[i - 1], path[i]) == .Elsewhere {
			return false
		}
	}
	type := sema.base_type(type_of_node(found, subject))
	if type == nil {
		return true
	}
	#partial switch _ in type.variant {
	case sema.Slice, sema.Basic:
		return false
	}
	return true
}

@(private)
collect_changes :: proc(found: ^Scan) {
	found.changes = make([dynamic]Change)
	found.escaped = make(map[int]bool)
	visitor := ast.Visitor{visit_changes, found}
	syntax.walk_with_bodies(&visitor, found.file, found.declaration, sema.bodies_in(found.session, found.file))
	slice.stable_sort_by(found.changes[:], proc(a, b: Change) -> bool {
		return a.at < b.at
	})
	found.first_change.key.from = -1
}

@(private = "file")
visit_changes :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	found := (^Scan)(visitor.data)
	#partial switch value in node.derived {
	case ^ast.Assign_Stmt:
		for source in value.rhs {
			note_boxing(found, source)
		}
		if value.op.kind != .In {
			for target in value.lhs {
				note_write(found, target, syntax.last_offset(value))
			}
		}
	case ^ast.Unary_Expr:
		if value.op.kind == .And && value.expr != nil {
			note_address(found, value.expr, value.end.offset)
		}
	case ^ast.Slice_Expr:
		if type := type_of_node(found, value.expr); type != nil && sema.holds_its_parts(type) {
			note_address(found, value.expr, value.end.offset)
		}
	case ^ast.Range_Stmt:
		note_aliases(found, value.vals, value.expr, value)
	case ^ast.Type_Switch_Stmt:
		if tag, is_tag := value.tag.derived.(^ast.Assign_Stmt); is_tag && len(tag.rhs) > 0 {
			note_aliases(found, tag.lhs, tag.rhs[0], value)
		}
	case ^ast.Value_Decl:
		for declared in value.values {
			note_boxing(found, declared)
		}
	case ^ast.Comp_Lit:
		for element in value.elems {
			note_boxing(found, value_of_argument(element))
		}
	case ^ast.Call_Expr:
		if !writes_its_arguments_out(found, value) {
			for argument in value.args {
				note_boxing(found, value_of_argument(argument))
			}
		}
		if !is_pure_call(found, value) {
			append(&found.changes, Change{at = value.close.offset, kind = .Call, name = syntax.source_of(found.file, value.expr)})
		}
	case ^ast.Selector_Call_Expr:
		if selector, is_selector := value.expr.derived.(^ast.Selector_Expr); is_selector && !is_indirect(type_of_node(found, selector.expr)) {
			note_address(found, selector.expr, value.end.offset)
		}
		append(&found.changes, Change{at = value.end.offset, kind = .Call, name = syntax.source_of(found.file, value.expr)})
	case ^ast.Proc_Lit:
		note_result_writes(found, value)
	}
	return visitor
}

@(private = "file")
note_boxing :: proc(found: ^Scan, value: ^ast.Expr) {
	if value == nil {
		return
	}
	#partial switch _ in value.derived {
	case ^ast.Ident, ^ast.Selector_Expr, ^ast.Index_Expr, ^ast.Matrix_Index_Expr, ^ast.Deref_Expr, ^ast.Type_Assertion, ^ast.Paren_Expr:
	case:
		return
	}
	expected := sema.base_type(sema.expected_of_expression(found.session, found.file, value))
	if expected == nil {
		return
	}
	if basic, is_basic := expected.variant.(sema.Basic); is_basic && basic.kind == .Any {
		note_address(found, value, value.end.offset)
	}
}

@(private = "file")
writes_its_arguments_out :: proc(found: ^Scan, call: ^ast.Call_Expr) -> bool {
	callee := ast.unparen_expr(call.expr)
	if selector, is_selector := callee.derived.(^ast.Selector_Expr); is_selector {
		callee = selector.field
	}
	operand, ok := sema.operand_of_expression(found.session, found.file, callee)
	if !ok || operand.symbol == nil || operand.symbol.package_ == nil {
		return false
	}
	directory := operand.symbol.package_.directory
	return strings.has_suffix(directory, "/core/fmt") || strings.has_suffix(directory, "/core/log")
}

@(private = "file")
Results :: struct {
	found: ^Scan,
	names: [dynamic]^ast.Ident,
}

@(private = "file")
note_result_writes :: proc(found: ^Scan, literal: ^ast.Proc_Lit) {
	if literal.type == nil || literal.type.results == nil || literal.body == nil {
		return
	}
	results := Results{found, make([dynamic]^ast.Ident, context.temp_allocator)}
	for field in literal.type.results.list {
		for name in field.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name != "_" && ident.pos.offset < ident.end.offset {
				append(&results.names, ident)
			}
		}
	}
	if len(results.names) == 0 {
		return
	}
	visitor := ast.Visitor{visit_exits, &results}
	syntax.walk_with_bodies(&visitor, found.file, literal.body, sema.bodies_in(found.session, found.file))
}

@(private = "file")
visit_exits :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	results := (^Results)(visitor.data)
	#partial switch value in node.derived {
	case ^ast.Proc_Lit:
		return nil
	case ^ast.Return_Stmt:
		if len(value.results) > 0 {
			note_results(results, syntax.last_offset(value))
		}
	case ^ast.Or_Return_Expr:
		note_results(results, value.end.offset)
	}
	return visitor
}

@(private = "file")
note_results :: proc(results: ^Results, at: int) {
	found := results.found
	for name in results.names {
		append(&found.changes, Change{at = at, kind = .Variable, target = {found.file.path, name.pos.offset}, name = name.name, is_assignment = true})
	}
}

@(private = "file")
note_aliases :: proc(found: ^Scan, names: []^ast.Expr, source: ^ast.Expr, statement: ^ast.Node) {
	for name in names {
		if name == nil {
			continue
		}
		reference := name.derived.(^ast.Unary_Expr) or_continue
		if reference.op.kind != .And || reference.expr == nil {
			continue
		}
		if source != nil {
			note_address(found, source, syntax.last_offset(statement))
		}
	}
}

@(private = "file")
note_write :: proc(found: ^Scan, target: ^ast.Expr, at: int) {
	storage := sema.storage_of(found.session, found.file, target)
	if changed, is_own := own_variable(found, storage.holder); is_own && !storage.is_through {
		append(&found.changes, Change{at = at, kind = .Variable, target = changed, name = storage.holder.name, is_assignment = true})
		if !storage.is_entry {
			return
		}
	}
	append(&found.changes, Change{at = at, kind = .Memory, name = syntax.source_of(found.file, target)})
}

@(private = "file")
note_address :: proc(found: ^Scan, target: ^ast.Expr, at: int) {
	storage := sema.storage_of(found.session, found.file, target)
	taken, is_own := own_variable(found, storage.holder)
	if !is_own || storage.is_through {
		return
	}
	found.escaped[taken.offset] = true
	append(&found.changes, Change{at = at, kind = .Variable, target = taken, name = storage.holder.name})
}

@(private)
own_variable :: proc(found: ^Scan, symbol: ^sema.Symbol) -> (target: sema.Target, is_own: bool) {
	if symbol == nil || !is_assignable(symbol) {
		return
	}
	target = sema.target_of(found.session, symbol) or_return
	is_own = target.path == found.file.path && found.start <= target.offset && target.offset < found.end
	return
}
