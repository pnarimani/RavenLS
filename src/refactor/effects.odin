package refactor

import "../sema"
import "../syntax"
import "core:odin/ast"

Effects :: struct {
	calls:          string,
	runs_later:     string,
	leaves:         string,
	placed:         string,
	of_folder:      string,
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

has_effects :: proc(effects: Effects) -> bool {
	return effects.calls != "" || effects.leaves != ""
}

may_be_changed :: proc(found: ^Scan, effects: Effects) -> bool {
	is_exposed := effects.reads_memory || effects.reads_anything
	for read in effects.reads {
		is_exposed ||= found.escaped[read.target.offset]
	}
	return is_exposed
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

@(private)
address_effects :: proc(found: ^Scan, place: ^ast.Expr) -> (effects: Effects) {
	effects.reads = make([dynamic]Read)
	walk := Walk{found, &effects}
	visitor := ast.Visitor{visit_effects, &walk}
	visit_address(&visitor, place)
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
	case ^ast.Proc_Lit:
		return nil
	case ^ast.Paren_Expr, ^ast.Basic_Lit, ^ast.Undef, ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr, ^ast.Or_Else_Expr, ^ast.Field_Value:
	case ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Fixed_Capacity_Dynamic_Array_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Map_Type, ^ast.Proc_Type, ^ast.Distinct_Type, ^ast.Bit_Set_Type, ^ast.Matrix_Type, ^ast.Typeid_Type, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Bit_Field_Type, ^ast.Poly_Type, ^ast.Helper_Type, ^ast.Relative_Type:
		return nil
	case ^ast.Implicit_Selector_Expr:
		return nil
	case ^ast.Value_Decl:
		for declared in value.values {
			ast.walk(visitor, declared)
		}
		return nil
	case ^ast.Implicit:
		effects.reads_memory = true
	case ^ast.Basic_Directive:
		switch value.name {
		case "line", "file", "directory", "procedure", "location", "caller_location", "caller_expression":
			effects.placed = syntax.source_of(found.file, value)
		case "load", "load_directory", "load_hash":
			effects.of_folder = syntax.source_of(found.file, value)
		}
	case ^ast.Selector_Expr:
		if is_constant(found, value) {
			return nil
		}
		if ident, is_ident := value.expr.derived.(^ast.Ident); is_ident {
			if base := name_at(found, ident.pos.offset); base != nil && base.written != nil && base.written.kind == .Import {
				field := name_at(found, value.field.pos.offset)
				effects.reads_memory ||= field == nil || field.written == nil || field.written.kind == .Variable
				note_later(found, effects, value.field)
				return nil
			}
		}
		if sema.holding_of(found.session, found.file, value, value.expr) == .Elsewhere {
			effects.reads_memory = true
			effects.can_panic = true
		}
		ast.walk(visitor, value.expr)
		return nil
	case ^ast.Deref_Expr:
		effects.reads_memory = true
		effects.can_panic = true
	case ^ast.Index_Expr:
		note_index(found, effects, value)
	case ^ast.Matrix_Index_Expr:
		effects.can_panic ||= !is_constant(found, value.row_index) || !is_constant(found, value.column_index)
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
	case ^ast.Binary_Expr:
		note_binary(found, effects, value)
	case ^ast.Type_Cast:
		note_conversion(found, effects, value, value.expr)
	case ^ast.Auto_Cast:
		note_conversion(found, effects, value, value.expr)
	case ^ast.Call_Expr:
		note_call(found, effects, value)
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
		type := type_of_node(found, value.expr)
		effects.reads_memory ||= is_indirect(type)
		effects.reads_anything ||= is_any(type)
	case ^ast.Comp_Lit:
		if type := sema.base_type(type_of_node(found, value)); type != nil {
			#partial switch _ in type.variant {
			case sema.Slice, sema.Dynamic_Array, sema.Map:
				effects.creates = true
			}
		}
	case:
		effects.reads_memory = true
		effects.can_panic = true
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
	case ^ast.Deref_Expr:
		ast.walk(visitor, node.expr)
		return
	case ^ast.Selector_Expr:
		if sema.holding_of(found.session, found.file, node, node.expr) == .Inside {
			visit_address(visitor, node.expr)
			return
		}
		if is_indirect(type_of_node(found, node.expr)) {
			ast.walk(visitor, node.expr)
			return
		}
	case ^ast.Index_Expr:
		if sema.holding_of(found.session, found.file, node, node.expr) == .Inside {
			effects.can_panic ||= !is_constant(found, node.index)
			visit_address(visitor, node.expr)
			ast.walk(visitor, node.index)
			return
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
		effects.reads_memory = true
		effects.reads_anything = true
		return
	}
	#partial switch symbol.kind {
	case .Variable:
		note_variable(found, effects, symbol)
	case .Parameter:
		if is_assignable(symbol) {
			note_variable(found, effects, symbol)
		} else {
			effects.reads_memory ||= sema.is_passed_by_reference(found.session, symbol)
		}
	case .Field:
		if is_member(name) {
			return
		}
		storage := sema.storage_of(found.session, found.file, ident)
		if storage.holder == nil || storage.is_through || storage.is_entry {
			effects.reads_memory = true
			effects.reads_anything = true
			return
		}
		note_variable(found, effects, storage.holder)
	case .Procedure, .Group:
		note_later(found, effects, ident)
	}
}

@(private = "file")
note_variable :: proc(found: ^Scan, effects: ^Effects, symbol: ^sema.Symbol) {
	target, is_own := own_variable(found, symbol)
	if !is_own {
		effects.reads_memory = true
		return
	}
	effects.reads_memory ||= is_static(symbol)
	append(&effects.reads, Read{symbol.name, target})
}

@(private = "file")
note_later :: proc(found: ^Scan, effects: ^Effects, ident: ^ast.Ident) {
	name := name_at(found, ident.pos.offset)
	if name == nil {
		return
	}
	symbol := name.symbol if name.symbol != nil else name.written
	if sema.runs_later(found.session, symbol) {
		effects.runs_later = syntax.source_of(found.file, ident)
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
	}
	effects.reads_memory = true
	effects.can_panic = true
}

@(private = "file")
note_binary :: proc(found: ^Scan, effects: ^Effects, binary: ^ast.Binary_Expr) {
	#partial switch binary.op.kind {
	case .Add, .Sub, .Mul, .And, .Or, .Xor, .And_Not, .Shl, .Shr, .Cmp_And, .Cmp_Or, .Ellipsis, .Range_Half, .Range_Full:
	case .Quo, .Mod, .Mod_Mod:
		effects.can_panic ||= !is_constant(found, binary.right)
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq:
		if !is_constant(found, binary) {
			effects.reads_memory ||= compares_memory(found, type_of_node(found, binary.left)) || compares_memory(found, type_of_node(found, binary.right))
		}
	case .In, .Not_In:
		type := sema.base_type(type_of_node(found, binary.right))
		if type == nil {
			effects.reads_memory = true
		} else if _, is_set := type.variant.(sema.Bit_Set); !is_set {
			effects.reads_memory = true
		}
	case:
		effects.reads_memory = true
		effects.can_panic = true
	}
}

@(private = "file")
compares_memory :: proc(found: ^Scan, type: ^sema.Type, depth := 0) -> bool {
	base := sema.base_type(type)
	if base == nil || depth > 8 {
		return true
	}
	#partial switch variant in base.variant {
	case sema.Basic:
		return .String in variant.families || variant.kind == .Cstring || variant.kind == .Cstring16 || variant.kind == .Any
	case sema.Struct:
		for field in variant.fields {
			if compares_memory(found, sema.type_of(found.session, field), depth + 1) {
				return true
			}
		}
		return false
	case sema.Union:
		for member in sema.variants_in(found.session, type) {
			if compares_memory(found, member, depth + 1) {
				return true
			}
		}
		return false
	case sema.Array:
		return compares_memory(found, variant.element, depth + 1)
	case sema.Enumerated_Array:
		return compares_memory(found, variant.element, depth + 1)
	}
	return false
}

@(private = "file")
note_conversion :: proc(found: ^Scan, effects: ^Effects, conversion: ^ast.Node, value: ^ast.Expr) {
	if is_constant(found, conversion) {
		return
	}
	to := type_of_node(found, conversion)
	effects.reads_memory ||= is_any(to) || is_string(to) && measures_memory(type_of_node(found, value))
}

@(private = "file")
note_call :: proc(found: ^Scan, effects: ^Effects, call: ^ast.Call_Expr) {
	if !is_pure_call(found, call) {
		if effects.calls == "" {
			effects.calls = syntax.source_of(found.file, call.expr)
		}
		effects.reads_memory = true
		if is_run_later(found, call) {
			effects.runs_later = syntax.source_of(found.file, call.expr)
		}
		return
	}
	if is_constant(found, call) {
		return
	}
	callee := ast.unparen_expr(call.expr)
	if operand, ok := sema.operand_of_expression(found.session, found.file, callee); ok && operand.mode == .Type {
		if len(call.args) == 1 {
			note_conversion(found, effects, call, call.args[0])
		}
		return
	}
	for argument in call.args {
		type := type_of_node(found, argument)
		effects.reads_memory ||= measures_memory(type) if len(call.args) == 1 else is_string(type)
	}
}

type_of_node :: proc(found: ^Scan, node: ^ast.Node) -> ^sema.Type {
	return sema.type_of_expression(found.session, found.file, node)
}

is_constant :: proc(found: ^Scan, node: ^ast.Node) -> bool {
	operand, ok := sema.operand_of_expression(found.session, found.file, node)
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
is_any :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic, is_basic := base.variant.(sema.Basic)
	return is_basic && basic.kind == .Any
}

@(private = "file")
is_string :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic, is_basic := base.variant.(sema.Basic)
	return is_basic && .String in basic.families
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
	return is_pure(found.session, found.file, call)
}

@(private)
is_pure :: proc(session: ^sema.Session, file: ^syntax.File, call: ^ast.Call_Expr) -> bool {
	callee := ast.unparen_expr(call.expr)
	#partial switch _ in callee.derived {
	case ^ast.Basic_Directive, ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Map_Type, ^ast.Proc_Type, ^ast.Distinct_Type, ^ast.Bit_Set_Type, ^ast.Matrix_Type, ^ast.Typeid_Type, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type:
		return true
	}
	if operand, ok := sema.operand_of_expression(session, file, callee); ok && operand.mode == .Type {
		return true
	}
	ident := callee
	if selector, is_selector := callee.derived.(^ast.Selector_Expr); is_selector {
		ident = selector.field
	}
	operand, ok := sema.operand_of_expression(session, file, ident)
	if !ok || operand.symbol == nil || sema.group_of_call(session, file, call) != nil {
		return false
	}
	#partial switch operand.symbol.kind {
	case .Type:
		return true
	case .Builtin:
		#partial switch operand.symbol.builtin {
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
is_assignable :: proc(symbol: ^sema.Symbol) -> bool {
	return symbol.kind == .Variable || symbol.kind == .Parameter && .Result in symbol.flags
}
