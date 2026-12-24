package refactor

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:strings"

Place :: struct {
	type:         ^sema.Type,
	is_chosen:    bool,
	is_converted: bool,
}

@(private = "file")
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
		return chosen_between(site, value), "", nil
	}
	if is_shift_amount(path) {
		return nil, "uint", nil
	}
	place := place_at(site, len(path) - 1)
	given := place.type
	if place.is_converted && !is_numeric(given) {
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

@(private = "file")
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

@(private = "file")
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
				if _, is_dependent := dependence(site.session, site.file, value); is_dependent && parent.op.kind != .Eq {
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

@(private = "file")
expected :: proc(site: Site, node: ^ast.Node) -> ^sema.Type {
	return sema.expected_of_expression(site.session, site.file, node)
}

@(private = "file")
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
	if type, is_typed := typed(site, other); is_typed {
		if _, is_dependent := dependence(site.session, site.file, cast(^ast.Expr)node); is_dependent {
			return {type = scalar_of(type)}
		}
		return {type = type}
	}
	return place_at(site, at - 1)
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

@(private = "file")
argument_place :: proc(site: Site, call: ^ast.Call_Expr, at: int) -> Place {
	node := site.path[at]
	if cast(^ast.Node)call.expr == node {
		return {}
	}
	callee := ast.unparen_expr(call.expr)
	operand, is_known := sema.operand_of_expression(site.session, site.file, callee)
	if is_known && operand.mode == .Type {
		return {type = type_of_part(site, call), is_converted = true}
	}
	if is_pure(site.session, site.file, call) {
		for argument in call.args {
			other := value_of_argument(argument)
			if cast(^ast.Node)other != node {
				if type, is_typed := typed(site, other); is_typed {
					return {type = type}
				}
			}
		}
		if is_computed_from_arguments(site.session, site.file, call) {
			return place_at(site, at - 1)
		}
		return {type = expected(site, node), is_chosen = true}
	}
	signature := sema.base_type(operand.type)
	if signature != nil {
		if procedure, is_procedure := signature.variant.(sema.Procedure); is_procedure && procedure.node != nil {
			field, name := parameter_of(procedure.node, call, node)
			if field != nil {
				if fixed := sibling_type(site, procedure.node, call, field); fixed != nil {
					return {type = fixed}
				}
				is_grouped := sema.group_of_call(site.session, site.file, call) != nil && !is_declared_in(site.session, site.file, call.expr, {"/base/runtime"})
				is_chosen := is_grouped || is_open_parameter(field, name)
				return {type = expected(site, node), is_chosen = is_chosen}
			}
		}
	}
	return {type = expected(site, node), is_chosen = sema.group_of_call(site.session, site.file, call) != nil}
}

@(private = "file")
parameter_of :: proc(signature: ^ast.Proc_Type, call: ^ast.Call_Expr, argument: ^ast.Node) -> (field: ^ast.Field, name: ^ast.Expr) {
	if signature == nil || signature.params == nil {
		return
	}
	named := ""
	position := -1
	for given, i in call.args {
		if pair, is_pair := given.derived.(^ast.Field_Value); is_pair {
			if cast(^ast.Node)pair == argument || cast(^ast.Node)pair.value == argument {
				ident := pair.field.derived.(^ast.Ident) or_else nil
				if ident == nil {
					return
				}
				named = ident.name
				break
			}
		} else if cast(^ast.Node)given == argument {
			position = i
			break
		}
	}
	if selector, is_selector := call.expr.derived.(^ast.Selector_Expr); is_selector && selector.op.kind == .Arrow_Right && position >= 0 {
		position += 1
	}
	index := 0
	for listed in signature.params.list {
		for candidate in listed.names {
			is_ellipsis := listed.type != nil && is_variadic(listed.type)
			if named != "" && parameter_name(candidate) == named || named == "" && position >= 0 && (index == position || is_ellipsis && position > index) {
				return listed, candidate
			}
			index += 1
		}
	}
	return
}

@(private = "file")
parameter_name :: proc(name: ^ast.Expr) -> string {
	#partial switch node in name.derived {
	case ^ast.Ident:
		return node.name
	case ^ast.Poly_Type:
		return node.type.name if node.type != nil else ""
	}
	return ""
}

@(private = "file")
is_variadic :: proc(type: ^ast.Expr) -> bool {
	_, is_ellipsis := type.derived.(^ast.Ellipsis)
	return is_ellipsis
}

@(private = "file")
is_open_parameter :: proc(field: ^ast.Field, name: ^ast.Expr) -> bool {
	if name != nil {
		if _, is_constant_parameter := name.derived.(^ast.Poly_Type); is_constant_parameter {
			return true
		}
	}
	if field.type == nil {
		return false
	}
	is_generic := false
	visitor := ast.Visitor {
		data = &is_generic,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if _, is_poly := node.derived.(^ast.Poly_Type); is_poly {
				(^bool)(visitor.data)^ = true
				return nil
			}
			return visitor
		},
	}
	ast.walk(&visitor, field.type)
	return is_generic
}

@(private = "file")
sibling_type :: proc(site: Site, signature: ^ast.Proc_Type, call: ^ast.Call_Expr, field: ^ast.Field) -> ^sema.Type {
	if field.type == nil {
		return nil
	}
	poly, is_poly := field.type.derived.(^ast.Poly_Type)
	if !is_poly || poly.type == nil {
		return nil
	}
	for argument in call.args {
		other := value_of_argument(argument)
		listed, _ := parameter_of(signature, call, other)
		if listed == nil || listed == field || listed.type == nil {
			continue
		}
		if ident, is_ident := listed.type.derived.(^ast.Ident); is_ident && ident.name == poly.type.name {
			if type, is_typed := typed(site, other); is_typed {
				return type
			}
		}
	}
	return nil
}

receives_code :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node) -> (callee: string, ok: bool) {
	for i := len(path) - 1; i > 0; i -= 1 {
		call := path[i - 1].derived.(^ast.Call_Expr) or_continue
		if cast(^ast.Node)call.expr == path[i] {
			continue
		}
		signature := sema.base_type(sema.type_of_expression(session, file, ast.unparen_expr(call.expr)))
		if signature == nil {
			continue
		}
		procedure := signature.variant.(sema.Procedure) or_continue
		if takes_code(procedure.node) && !is_declared_in(session, file, call.expr, {"/base/runtime", "/core/log", "/core/testing"}) {
			return syntax.source_of(file, call.expr), true
		}
	}
	return
}

@(private)
is_declared_in :: proc(session: ^sema.Session, file: ^syntax.File, callee: ^ast.Expr, directories: []string) -> bool {
	ident := ast.unparen_expr(callee)
	if selector, is_selector := ident.derived.(^ast.Selector_Expr); is_selector {
		ident = selector.field
	}
	operand, ok := sema.operand_of_expression(session, file, ident)
	if !ok || operand.symbol == nil || operand.symbol.package_ == nil {
		return false
	}
	for directory in directories {
		if strings.has_suffix(operand.symbol.package_.directory, directory) {
			return true
		}
	}
	return false
}

@(private = "file")
takes_code :: proc(signature: ^ast.Proc_Type) -> bool {
	if signature == nil || signature.params == nil {
		return false
	}
	for field in signature.params.list {
		value := field.default_value
		if value == nil {
			continue
		}
		if call, is_call := value.derived.(^ast.Call_Expr); is_call {
			value = call.expr
		}
		if directive, is_directive := value.derived.(^ast.Basic_Directive); is_directive && directive.name == "caller_expression" {
			return true
		}
	}
	return false
}

value_of_argument :: proc(argument: ^ast.Expr) -> ^ast.Expr {
	pair, is_pair := argument.derived.(^ast.Field_Value)
	return pair.value if is_pair else argument
}
