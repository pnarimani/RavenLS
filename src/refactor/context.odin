package refactor

import "../sema"
import "../syntax"
import "core:odin/ast"

Place :: struct {
	type:         ^sema.Type,
	is_chosen:    bool,
	is_converted: bool,
}

@(private)
Site :: struct {
	session: ^sema.Session,
	file:    ^syntax.File,
	path:    []^ast.Node,
	same:    sema.Target,
}

written_type :: proc(found: ^Scan, path: []^ast.Node) -> (type: ^sema.Type, written_as: string, reason: Reason) {
	value := ast.unparen_expr(cast(^ast.Expr)path[len(path) - 1])
	default_name, is_dependent := context_dependence(found, value)
	site := Site{found.session, found.file, path, {}}
	if is_length(site, value) {
		given := place_at(site, len(path) - 1).type
		if given != nil && sema.text_of_type(found.session, given, context.temp_allocator) == "uint" {
			return nil, "uint", nil
		}
		return
	}
	if !is_dependent {
		if sema.is_shaped_by_hint(value) {
			if given := place_at(site, len(path) - 1).type; sema.holds_its_parts(given) || is_bit_set(given) {
				return given, "", nil
			}
		}
		return chosen_between(site, value), "", nil
	}
	if is_shift_amount(path) {
		return nil, "uint", nil
	}
	place := place_at(site, len(path) - 1)
	given := place.type
	if place.is_converted && !is_numeric(given) && !is_string_only_of_constants(given) {
		given = nil
	}
	if given != nil && !fits_default(given, default_name) {
		given = nil
	}
	if given == nil {
		if wider := wider_default(found, path, default_name); wider != default_name {
			return nil, wider, nil
		}
	}
	if given != nil {
		if default_name != "" && sema.text_of_type(found.session, given) == default_name {
			return
		}
		return given, "", nil
	}
	if default_name != "" {
		return
	}
	own := sema.type_of_expression(found.session, found.file, value)
	if own == nil {
		own = sema.type_between(found.session, found.file, value.pos.offset, value.end.offset)
	}
	if own == nil {
		return nil, "", "the type of the expression is unknown"
	}
	return own, "", nil
}

place_type :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node, same: sema.Target = {}) -> Place {
	return place_at({session, file, path, same}, len(path) - 1)
}

fits_context :: proc(found: ^Scan, path: []^ast.Node) -> bool {
	default_name, is_dependent := context_dependence(found, ast.unparen_expr(cast(^ast.Expr)path[len(path) - 1]))
	if !is_dependent || default_name == "" || is_shift_amount(path) {
		return true
	}
	given := place_at({found.session, found.file, path, {}}, len(path) - 1).type
	if basic, is_basic := basic_of(given); is_basic && basic.name == "any" {
		return true
	}
	return given == nil || fits_default(given, default_name)
}

@(private = "file")
chosen_between :: proc(site: Site, value: ^ast.Expr) -> ^sema.Type {
	left, right: ^ast.Expr
	#partial switch node in value.derived {
	case ^ast.Ternary_If_Expr:
		left, right = node.x, node.y
	case ^ast.Ternary_When_Expr:
		left, right = node.x, node.y
	case ^ast.Or_Else_Expr:
		left, right = node.x, node.y
	case:
		return nil
	}
	_, is_left_dependent := dependence(site.session, site.file, left)
	_, is_right_dependent := dependence(site.session, site.file, right)
	if is_left_dependent && is_right_dependent {
		return nil
	}
	own := type_of_part(site, right if is_left_dependent else left)
	given := place_at(site, len(site.path) - 1).type
	if given == nil || own == nil {
		return nil
	}
	if !is_left_dependent && !is_right_dependent {
		return given if !is_written_alike(site, own, type_of_part(site, right)) else nil
	}
	if !is_union(given) && is_written_alike(site, given, own) {
		return nil
	}
	return given
}

@(private = "file")
is_written_alike :: proc(site: Site, first, second: ^sema.Type) -> bool {
	return first != nil && second != nil && sema.text_of_type(site.session, first, context.temp_allocator) == sema.text_of_type(site.session, second, context.temp_allocator)
}

@(private = "file")
is_union :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	_, ok := base.variant.(sema.Union)
	return ok
}

@(private)
type_of_part :: proc(site: Site, expression: ^ast.Expr) -> ^sema.Type {
	if operand, ok := sema.operand_of_expression(site.session, site.file, expression); ok {
		return operand.type
	}
	return sema.type_between(site.session, site.file, expression.pos.offset, expression.end.offset)
}

@(private = "file")
basic_of :: proc(type: ^sema.Type) -> (basic: sema.Basic, ok: bool) {
	base := sema.base_type(type)
	if base == nil {
		return
	}
	return base.variant.(sema.Basic)
}

@(private = "file")
is_numeric :: proc(type: ^sema.Type) -> bool {
	basic, is_basic := basic_of(type)
	return is_basic && basic.families & sema.NUMERIC != {}
}

@(private = "file")
is_length :: proc(site: Site, node: ^ast.Expr) -> bool {
	if node == nil {
		return false
	}
	#partial switch value in node.derived {
	case ^ast.Paren_Expr:
		return is_length(site, value.expr)
	case ^ast.Unary_Expr:
		return value.op.kind != .And && is_length(site, value.expr)
	case ^ast.Binary_Expr:
		#partial switch value.op.kind {
		case .Add, .Sub, .Mul, .Quo, .Mod, .Mod_Mod, .And, .Or, .Xor, .And_Not:
			first, second := is_length(site, value.left), is_length(site, value.right)
			return first && (second || is_untyped(site, value.right)) || second && is_untyped(site, value.left)
		}
	case ^ast.Ternary_If_Expr:
		first, second := is_length(site, value.x), is_length(site, value.y)
		return first && (second || is_untyped(site, value.y)) || second && is_untyped(site, value.x)
	case ^ast.Call_Expr:
		callee := ast.unparen_expr(value.expr)
		operand, ok := sema.operand_of_expression(site.session, site.file, callee)
		if !ok || operand.mode != .Builtin || operand.symbol == nil || operand.symbol.name != "len" && operand.symbol.name != "cap" {
			return false
		}
		whole, known := sema.operand_of_expression(site.session, site.file, value)
		return known && whole.mode != .Constant
	}
	return false
}

@(private = "file")
is_untyped :: proc(site: Site, node: ^ast.Expr) -> bool {
	default_name, is_dependent := dependence(site.session, site.file, node)
	return is_dependent && default_name != ""
}

@(private = "file")
wider_default :: proc(found: ^Scan, path: []^ast.Node, default_name: string) -> string {
	for i := len(path) - 1; i > 0; i -= 1 {
		other: ^ast.Expr
		#partial switch parent in path[i - 1].derived {
		case ^ast.Paren_Expr:
			continue
		case ^ast.Ternary_If_Expr:
			other = parent.y if parent.x == path[i] else parent.x if parent.y == path[i] else nil
		case ^ast.Ternary_When_Expr:
			other = parent.y if parent.x == path[i] else parent.x if parent.y == path[i] else nil
		}
		if name, is_dependent := context_dependence(found, other); is_dependent && rank_of(name) > rank_of(default_name) {
			return name
		}
		break
	}
	return default_name
}

@(private = "file")
is_shift_amount :: proc(path: []^ast.Node) -> bool {
	for i := len(path) - 1; i > 0; i -= 1 {
		#partial switch parent in path[i - 1].derived {
		case ^ast.Paren_Expr:
		case ^ast.Binary_Expr:
			return (parent.op.kind == .Shl || parent.op.kind == .Shr) && parent.right == path[i]
		case ^ast.Assign_Stmt:
			return parent.op.kind == .Shl_Eq || parent.op.kind == .Shr_Eq
		case:
			return false
		}
	}
	return false
}

fits_default :: proc(type: ^sema.Type, default_name: string) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case sema.Generic:
		return false
	case sema.Union:
		return true
	case sema.Basic:
		if variant.name == "any" || .Untyped in variant.families {
			return false
		}
		switch default_name {
		case "int":
			return variant.families & sema.NUMERIC != {}
		case "rune":
			return .Rune in variant.families || .Integer in variant.families
		case "f64":
			return .Float in variant.families || .Complex in variant.families || .Quaternion in variant.families
		case "string":
			return .String in variant.families
		case "bool":
			return .Boolean in variant.families
		case "complex128":
			return .Complex in variant.families || .Quaternion in variant.families
		}
		return true
	}
	return default_name == ""
}

@(private)
place_at :: proc(site: Site, at: int) -> Place {
	if at == 0 {
		return {}
	}
	path := site.path
	node := path[at]
	#partial switch parent in path[at - 1].derived {
	case ^ast.Paren_Expr:
		return place_at(site, at - 1)
	case ^ast.Unary_Expr:
		if parent.op.kind == .And {
			return {}
		}
		return place_at(site, at - 1)
	case ^ast.Binary_Expr:
		return operand_place(site, parent, at)
	case ^ast.Ternary_If_Expr:
		if parent.cond == node {
			return {}
		}
		return beside_place(site, parent.y if parent.x == node else parent.x, at)
	case ^ast.Ternary_When_Expr:
		if parent.cond == node {
			return {}
		}
		return beside_place(site, parent.y if parent.x == node else parent.x, at)
	case ^ast.Or_Else_Expr:
		if parent.y == node {
			return {type = typed(site, parent.x) or_else nil}
		}
		return place_at(site, at - 1)
	case ^ast.Index_Expr:
		if parent.index != node {
			return {}
		}
		return {type = key_type(typed(site, parent.expr) or_else nil)}
	case ^ast.Slice_Expr, ^ast.If_Stmt, ^ast.For_Stmt, ^ast.Range_Stmt, ^ast.Switch_Stmt, ^ast.When_Stmt, ^ast.Expr_Stmt:
		return {}
	case ^ast.Call_Expr:
		return argument_place(site, parent, at)
	case ^ast.Return_Stmt:
		return {type = returned_type(site, parent, at)}
	case ^ast.Field_Value:
		if at >= 2 {
			#partial switch holder in path[at - 2].derived {
			case ^ast.Call_Expr:
				if parent.value == node {
					return argument_place(site, holder, at)
				}
			case ^ast.Comp_Lit:
				return {type = element_type(site, holder, parent, node == cast(^ast.Node)parent.field)}
			}
		}
	case ^ast.Comp_Lit:
		if cast(^ast.Node)parent.type == node {
			return {}
		}
		return {type = element_type(site, parent, node, false)}
	case ^ast.Value_Decl:
		if parent.type == nil {
			return {}
		}
		return {type = type_of_part(site, parent.type)}
	case ^ast.Assign_Stmt:
		for value, i in parent.rhs {
			if cast(^ast.Node)value == node && i < len(parent.lhs) {
				type := typed(site, parent.lhs[i]) or_else nil
				if is_splat(site, value) && parent.op.kind != .Eq {
					return {type = scalar_of(type)}
				}
				return {type = type}
			}
		}
		return {}
	case ^ast.Case_Clause:
		if at >= 3 {
			if switched, is_switch := path[at - 3].derived.(^ast.Switch_Stmt); is_switch && switched.cond != nil {
				return {type = typed(site, switched.cond) or_else nil}
			}
		}
		return {}
	}
	return {type = expected(site, node)}
}

@(private = "file")
returned_type :: proc(site: Site, statement: ^ast.Return_Stmt, at: int) -> ^sema.Type {
	#reverse for node in site.path[:at] {
		literal := node.derived.(^ast.Proc_Lit) or_continue
		for result, i in statement.results {
			if cast(^ast.Node)result == site.path[at] {
				return sema.result_type(site.session, site.file, literal, i)
			}
		}
		break
	}
	return expected(site, site.path[at])
}

@(private = "file")
beside_place :: proc(site: Site, other: ^ast.Expr, at: int) -> Place {
	if type, is_typed := typed(site, other); is_typed {
		return {type = type}
	}
	return place_at(site, at - 1)
}

@(private)
expected :: proc(site: Site, node: ^ast.Node) -> ^sema.Type {
	return sema.expected_of_expression(site.session, site.file, node)
}

@(private)
typed :: proc(site: Site, expression: ^ast.Expr) -> (type: ^sema.Type, ok: bool) {
	if expression == nil || is_length(site, expression) {
		return
	}
	if _, is_dependent := dependence(site.session, site.file, expression); is_dependent {
		return
	}
	if ident, is_ident := ast.unparen_expr(expression).derived.(^ast.Ident); is_ident && site.same != {} {
		if operand, known := sema.operand_of_expression(site.session, site.file, ident); known && sema.is_target(site.session, operand.symbol, site.same) {
			return
		}
	}
	type = type_of_part(site, expression)
	return type, type != nil && sema.default_type(type) == type
}

@(private = "file")
operand_place :: proc(site: Site, binary: ^ast.Binary_Expr, at: int) -> Place {
	node := site.path[at]
	is_left := cast(^ast.Node)binary.left == node
	other := binary.right if is_left else binary.left
	#partial switch binary.op.kind {
	case .Cmp_And, .Cmp_Or:
		return place_at(site, at - 1)
	case .Shl, .Shr:
		return place_at(site, at - 1) if is_left else {}
	case .In, .Not_In:
		if is_left {
			if set, is_typed := typed(site, binary.right); is_typed {
				if base := sema.base_type(set); base != nil {
					#partial switch variant in base.variant {
					case sema.Bit_Set:
						return {type = variant.element}
					case sema.Map:
						return {type = variant.key}
					}
				}
			}
		}
		return {type = expected(site, node)}
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq, .Ellipsis, .Range_Half, .Range_Full:
		return {type = typed(site, other) or_else nil}
	}
	value := cast(^ast.Expr)node
	if type, is_typed := typed(site, other); is_typed && (sema.holds_its_parts(type) || is_bit_set(type) || !holds_literal(value)) {
		return {type = scalar_of(type) if is_splat(site, value) else type}
	}
	place := place_at(site, at - 1)
	if holds_literal(other) && is_splat(site, value) {
		place.type = scalar_of(place.type)
	}
	return place
}

@(private = "file")
is_bit_set :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	_, ok := base.variant.(sema.Bit_Set)
	return ok
}

@(private = "file")
is_string_only_of_constants :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic := base.variant.(sema.Basic) or_return
	return .String in basic.families && basic.name != "string"
}

@(private = "file")
holds_literal :: proc(value: ^ast.Expr) -> bool {
	#partial switch node in value.derived {
	case ^ast.Comp_Lit:
		return node.type == nil
	case ^ast.Paren_Expr:
		return holds_literal(node.expr)
	case ^ast.Unary_Expr:
		return holds_literal(node.expr)
	case ^ast.Binary_Expr:
		return !sema.is_comparison(node.op.kind) && (holds_literal(node.left) || holds_literal(node.right))
	case ^ast.Ternary_If_Expr:
		return holds_literal(node.x) || holds_literal(node.y)
	case ^ast.Ternary_When_Expr:
		return holds_literal(node.x) || holds_literal(node.y)
	}
	return false
}

@(private = "file")
is_splat :: proc(site: Site, value: ^ast.Expr) -> bool {
	default_name, is_dependent := dependence(site.session, site.file, value)
	return is_dependent && default_name != ""
}

scalar_of :: proc(type: ^sema.Type) -> ^sema.Type {
	base := sema.base_type(type)
	if base == nil {
		return type
	}
	#partial switch variant in base.variant {
	case sema.Array:
		return variant.element
	case sema.Enumerated_Array:
		return variant.element
	}
	return type
}

key_type :: proc(indexed: ^sema.Type) -> ^sema.Type {
	base := sema.base_type(indexed)
	if base == nil {
		return nil
	}
	#partial switch variant in base.variant {
	case sema.Map:
		return variant.key
	case sema.Enumerated_Array:
		return variant.index
	}
	return nil
}

@(private = "file")
element_type :: proc(site: Site, literal: ^ast.Comp_Lit, element: ^ast.Node, is_key: bool) -> ^sema.Type {
	base := sema.base_type(type_of_part(site, literal))
	if base == nil {
		return nil
	}
	pair, is_pair := element.derived.(^ast.Field_Value)
	#partial switch variant in base.variant {
	case sema.Array:
		return nil if is_key else variant.element
	case sema.Enumerated_Array:
		return variant.index if is_key else variant.element
	case sema.Slice:
		return nil if is_key else variant.element
	case sema.Dynamic_Array:
		return nil if is_key else variant.element
	case sema.Fixed_Dynamic_Array:
		return nil if is_key else variant.element
	case sema.Matrix:
		return variant.element
	case sema.Bit_Set:
		return variant.element
	case sema.Map:
		return variant.key if is_key else variant.value
	case sema.Bit_Field:
		if is_pair && !is_key {
			return member_type(site, literal, pair.field.derived.(^ast.Ident) or_else nil)
		}
		return nil
	case sema.Struct:
		if is_key {
			return nil
		}
		if is_pair {
			name := pair.field.derived.(^ast.Ident) or_else nil
			return member_type(site, literal, name)
		}
		for given, i in literal.elems {
			if cast(^ast.Node)given == element && i < len(variant.fields) {
				return sema.type_of(site.session, variant.fields[i])
			}
		}
		return nil
	}
	return expected(site, element)
}

@(private = "file")
member_type :: proc(site: Site, literal: ^ast.Comp_Lit, name: ^ast.Ident) -> ^sema.Type {
	if name == nil {
		return nil
	}
	for member in sema.members_of(site.session, type_of_part(site, literal), context.temp_allocator) {
		if member.symbol.name == name.name {
			return sema.type_of(site.session, member.symbol)
		}
	}
	return nil
}

