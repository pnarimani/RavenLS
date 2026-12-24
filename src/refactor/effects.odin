package refactor

import "../sema"
import "../syntax"
import "core:fmt"
import "core:odin/ast"

Effects :: struct {
	calls:          string,
	runs_later:     string,
	leaves:         string,
	can_panic:      bool,
	creates:        bool,
	reads_memory:   bool,
	reads_anything: bool,
	reads:          [dynamic]Read,
}

Read :: struct {
	name:   string,
	target: sema.Target,
}

Change_Kind :: enum u8 {
	Variable,
	Memory,
	Call,
}

Change :: struct {
	at:     int,
	kind:   Change_Kind,
	target: sema.Target,
	name:   string,
}

has_effects :: proc(effects: Effects) -> bool {
	return effects.calls != "" || effects.leaves != ""
}

@(private = "file")
Walk :: struct {
	scan:    ^Scan,
	effects: ^Effects,
}

effects_of :: proc(found: ^Scan, node: ^ast.Node) -> (effects: Effects) {
	effects.reads = make([dynamic]Read)
	walk := Walk{found, &effects}
	visitor := ast.Visitor{visit_effects, &walk}
	ast.walk(&visitor, node)
	return
}

@(private = "file")
visit_effects :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	walk := (^Walk)(visitor.data)
	found, effects := walk.scan, walk.effects
	#partial switch value in node.derived {
	case ^ast.Ident:
		note_read(found, effects, value)
		return nil
	case ^ast.Implicit:
		effects.reads_memory = true
	case ^ast.Proc_Lit:
		return nil
	case ^ast.Selector_Expr:
		if ident, is_ident := value.expr.derived.(^ast.Ident); is_ident {
			if base := name_at(found, ident.pos.offset); base != nil && base.written != nil && base.written.kind == .Import {
				field := name_at(found, value.field.pos.offset)
				effects.reads_memory ||= field == nil || field.written == nil || field.written.kind == .Variable
				return nil
			}
		}
		if is_indirect(type_of_node(found, value.expr)) {
			effects.reads_memory = true
			effects.can_panic = true
		}
		ast.walk(visitor, value.expr)
		return nil
	case ^ast.Implicit_Selector_Expr:
		return nil
	case ^ast.Deref_Expr:
		effects.reads_memory = true
		effects.can_panic = true
	case ^ast.Index_Expr:
		note_index(found, effects, value)
	case ^ast.Slice_Expr:
		effects.can_panic = true
		if type := type_of_node(found, value.expr); type != nil && sema.holds_its_parts(type) {
			visit_address(visitor, value.expr)
			ast.walk(visitor, value.low)
			ast.walk(visitor, value.high)
			return nil
		}
	case ^ast.Unary_Expr:
		if value.op.kind == .And && value.expr != nil {
			visit_address(visitor, value.expr)
			return nil
		}
	case ^ast.Call_Expr:
		if !is_pure_call(found, value) {
			if effects.calls == "" {
				effects.calls = syntax.source_of(found.file, value.expr)
			}
			effects.reads_memory = true
			if is_run_later(found, value) {
				effects.runs_later = syntax.source_of(found.file, value.expr)
			}
		} else if len(value.args) == 1 && measures_memory(type_of_node(found, value.args[0])) {
			effects.reads_memory = true
		}
	case ^ast.Selector_Call_Expr:
		if effects.calls == "" {
			effects.calls = syntax.source_of(found.file, value.expr)
		}
		effects.reads_memory = true
	case ^ast.Or_Return_Expr:
		effects.leaves = value.token.text
	case ^ast.Or_Branch_Expr:
		effects.leaves = value.token.text
	case ^ast.Type_Assertion:
		effects.can_panic = true
		effects.reads_memory ||= is_indirect(type_of_node(found, value.expr))
	case ^ast.Comp_Lit:
		if type := sema.base_type(type_of_node(found, value)); type != nil {
			#partial switch _ in type.variant {
			case sema.Slice, sema.Dynamic_Array, sema.Map:
				effects.creates = true
			}
		}
	case ^ast.Binary_Expr:
		#partial switch value.op.kind {
		case .Quo, .Mod, .Mod_Mod:
			effects.can_panic ||= !is_constant(found, value.right)
		}
	}
	return visitor
}

@(private = "file")
visit_address :: proc(visitor: ^ast.Visitor, place: ^ast.Expr) {
	walk := (^Walk)(visitor.data)
	found, effects := walk.scan, walk.effects
	#partial switch node in place.derived {
	case ^ast.Ident:
		return
	case ^ast.Paren_Expr:
		visit_address(visitor, node.expr)
		return
	case ^ast.Selector_Expr:
		if !is_indirect(type_of_node(found, node.expr)) {
			visit_address(visitor, node.expr)
			return
		}
	case ^ast.Index_Expr:
		if type := type_of_node(found, node.expr); type != nil && sema.holds_its_parts(type) {
			if base := sema.base_type(type); base != nil {
				if _, is_table := base.variant.(sema.Map); !is_table {
					effects.can_panic ||= !is_constant(found, node.index)
					visit_address(visitor, node.expr)
					ast.walk(visitor, node.index)
					return
				}
			}
		}
	case ^ast.Comp_Lit:
		effects.creates = true
	}
	ast.walk(visitor, place)
}

@(private = "file")
note_read :: proc(found: ^Scan, effects: ^Effects, ident: ^ast.Ident) {
	name := name_at(found, ident.pos.offset)
	if name == nil {
		return
	}
	symbol := name.written
	if symbol == nil {
		effects.reads_anything = true
		return
	}
	#partial switch symbol.kind {
	case .Variable:
		if !name.is_local || found.aliases[name.target.offset] || is_static(symbol) {
			effects.reads_memory = true
			return
		}
		append(&effects.reads, Read{ident.name, name.target})
	case .Field:
		if !is_member(name) {
			effects.reads_memory = true
			effects.reads_anything = true
		}
	}
}

@(private = "file")
note_index :: proc(found: ^Scan, effects: ^Effects, index: ^ast.Index_Expr) {
	type := sema.base_type(type_of_node(found, index.expr))
	if type == nil {
		effects.reads_memory, effects.can_panic = true, true
		return
	}
	#partial switch variant in type.variant {
	case sema.Array, sema.Enumerated_Array, sema.Matrix:
		effects.can_panic ||= !is_constant(found, index.index)
		return
	case sema.Map:
		effects.reads_memory = true
		return
	case sema.Basic:
		effects.can_panic = true
		return
	}
	effects.reads_memory = true
	effects.can_panic = true
}

type_of_node :: proc(found: ^Scan, node: ^ast.Node) -> ^sema.Type {
	return sema.type_of_expression(found.session, found.file, node)
}

is_constant :: proc(found: ^Scan, node: ^ast.Node) -> bool {
	operand, ok := sema.operand_between(found.session, found.file, node.pos.offset, node.end.offset)
	return ok && operand.mode == .Constant
}

is_indirect :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return true
	}
	#partial switch _ in base.variant {
	case sema.Pointer, sema.Multi_Pointer, sema.Soa_Pointer:
		return true
	}
	return false
}

@(private = "file")
measures_memory :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case sema.Pointer:
		return true
	case sema.Basic:
		return variant.kind == .Cstring || variant.kind == .Cstring16
	}
	return false
}

is_run_later :: proc(found: ^Scan, call: ^ast.Call_Expr) -> bool {
	ident := ast.unparen_expr(call.expr)
	if selector, is_selector := ident.derived.(^ast.Selector_Expr); is_selector {
		ident = selector.field
	}
	name := name_at(found, ident.pos.offset)
	if name == nil {
		return false
	}
	symbol := name.symbol if name.symbol != nil else name.written
	return sema.runs_later(found.session, symbol)
}

is_pure_call :: proc(found: ^Scan, call: ^ast.Call_Expr) -> bool {
	callee := ast.unparen_expr(call.expr)
	#partial switch _ in callee.derived {
	case ^ast.Basic_Directive, ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Map_Type, ^ast.Proc_Type, ^ast.Distinct_Type, ^ast.Bit_Set_Type, ^ast.Matrix_Type, ^ast.Typeid_Type, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type:
		return true
	}
	if operand, ok := sema.operand_of_expression(found.session, found.file, callee); ok && operand.mode == .Type {
		return true
	}
	ident := callee
	if selector, is_selector := callee.derived.(^ast.Selector_Expr); is_selector {
		ident = selector.field
	}
	name := name_at(found, ident.pos.offset)
	if name == nil || name.written == nil {
		return false
	}
	#partial switch name.written.kind {
	case .Type:
		return true
	case .Builtin:
		#partial switch name.written.builtin {
		case .None, .Unreachable, .Intrinsic:
			return false
		}
		return true
	}
	return false
}

@(private = "file")
is_static :: proc(symbol: ^sema.Symbol) -> bool {
	_, is_marked := sema.attribute_of(symbol, "static")
	_, is_local_to_thread := sema.attribute_of(symbol, "thread_local")
	return is_marked || is_local_to_thread
}

@(private)
collect_changes :: proc(found: ^Scan) {
	found.changes = make([dynamic]Change)
	found.escaped = make(map[int]bool)
	found.aliases = make(map[int]bool)
	visitor := ast.Visitor{visit_changes, found}
	syntax.walk_with_bodies(&visitor, found.file, found.declaration, syntax.PARSE_AGAIN)
}

@(private = "file")
visit_changes :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	found := (^Scan)(visitor.data)
	#partial switch value in node.derived {
	case ^ast.Assign_Stmt:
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
	case ^ast.Call_Expr:
		if !is_pure_call(found, value) {
			append(&found.changes, Change{at = value.close.offset, kind = .Call, name = syntax.source_of(found.file, value.expr)})
		}
	case ^ast.Selector_Call_Expr:
		append(&found.changes, Change{at = value.end.offset, kind = .Call, name = syntax.source_of(found.file, value.expr)})
	}
	return visitor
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
		found.aliases[reference.expr.pos.offset] = true
		if source != nil {
			note_address(found, source, syntax.last_offset(statement))
		}
	}
}

@(private = "file")
note_write :: proc(found: ^Scan, target: ^ast.Expr, at: int) {
	name, is_through, is_map := storage_of(found, target)
	if name != nil && is_own_variable(found, name) && (!is_through || is_map) {
		append(&found.changes, Change{at = at, kind = .Variable, target = name.target, name = found.file.text[name.start:name.end]})
		if !is_map {
			return
		}
	}
	append(&found.changes, Change{at = at, kind = .Memory, name = syntax.source_of(found.file, target)})
}

@(private = "file")
note_address :: proc(found: ^Scan, target: ^ast.Expr, at: int) {
	name, is_through, _ := storage_of(found, target)
	if name == nil || is_through || !is_own_variable(found, name) {
		return
	}
	found.escaped[name.target.offset] = true
	append(&found.changes, Change{at = at, kind = .Variable, target = name.target, name = found.file.text[name.start:name.end]})
}

@(private = "file")
is_own_variable :: proc(found: ^Scan, name: ^Name) -> bool {
	symbol := name.written
	return symbol != nil && symbol.kind == .Variable && name.is_local && !found.aliases[name.target.offset]
}

storage_of :: proc(found: ^Scan, expression: ^ast.Expr) -> (root: ^Name, is_through, is_map: bool) {
	current := expression
	for current != nil {
		#partial switch node in current.derived {
		case ^ast.Ident:
			return name_at(found, node.pos.offset), is_through, is_map
		case ^ast.Paren_Expr:
			current = node.expr
		case ^ast.Selector_Expr:
			if ident, is_ident := node.expr.derived.(^ast.Ident); is_ident {
				if base := name_at(found, ident.pos.offset); base != nil && base.written != nil && base.written.kind == .Import {
					return name_at(found, node.field.pos.offset), true, is_map
				}
			}
			is_through ||= is_indirect(type_of_node(found, node.expr))
			current = node.expr
		case ^ast.Index_Expr:
			type := type_of_node(found, node.expr)
			if base := sema.base_type(type); base != nil {
				if _, is_table := base.variant.(sema.Map); is_table {
					is_map = true
					is_through = true
				}
			}
			is_through ||= type == nil || !sema.holds_its_parts(type)
			current = node.expr
		case ^ast.Matrix_Index_Expr:
			current = node.expr
		case ^ast.Slice_Expr:
			is_through = true
			current = node.expr
		case ^ast.Type_Assertion:
			current = node.expr
		case ^ast.Deref_Expr:
			is_through = true
			current = node.expr
		case:
			return nil, true, is_map
		}
	}
	return nil, true, is_map
}

changes_between :: proc(found: ^Scan, effects: Effects, from, to: int) -> (reason: string) {
	for change in found.changes {
		if change.at <= from || change.at > to {
			continue
		}
		if change.kind == .Variable {
			for read in effects.reads {
				if read.target == change.target {
					return fmt.aprintf("'%s' is changed in between", read.name)
				}
			}
			if effects.reads_anything {
				return fmt.aprintf("'%s' is changed in between", change.name)
			}
			continue
		}
		is_exposed := effects.reads_memory || effects.reads_anything
		for read in effects.reads {
			is_exposed ||= found.escaped[read.target.offset]
		}
		if is_exposed {
			if change.kind == .Call {
				return fmt.aprintf("'%s' is called in between and may change what is read", change.name)
			}
			return fmt.aprintf("the assignment to '%s' may change what is read", change.name)
		}
	}
	return ""
}

changes_before_use :: proc(found: ^Scan, effects: Effects, from: int, path: []^ast.Node) -> (reason: string) {
	to := path[len(path) - 1].pos.offset
	if reason = changes_between(found, effects, from, to); reason != "" {
		return
	}
	for node, i in path {
		start, end := syntax.extent_of(node)
		if start <= from {
			continue
		}
		#partial switch statement in node.derived {
		case ^ast.For_Stmt:
			if i + 1 >= len(path) || path[i + 1] != cast(^ast.Node)statement.init {
				reason = changes_between(found, effects, start, end)
			}
		case ^ast.Range_Stmt:
			if i + 1 >= len(path) || path[i + 1] != cast(^ast.Node)statement.expr {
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
