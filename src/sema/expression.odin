package sema

import "core:mem"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

@(private)
record :: proc(c: ^Program, scope: ^Scope, node: ^ast.Node, operand: Operand, expected: ^Type) {
	if scope.is_instance || c.is_aborted {
		return
	}
	package_ := scope.file.package_
	finding := package_.memo[node]
	if finding == nil {
		finding = new(Finding, package_.allocator)
		package_.memo[node] = finding
	}
	value: ^Value
	if operand.value != nil {
		value = finding.value if finding.value != nil else new(Value, package_.allocator)
		value^ = operand.value
	}
	finding^ = {operand.type, operand.symbol, expected, value, operand.mode}
}

@(private)
operand_of_finding :: proc(finding: ^Finding) -> Operand {
	return {mode = finding.mode, type = finding.type, value = finding.value^ if finding.value != nil else nil, symbol = finding.symbol}
}

@(private)
check_value :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr, hint: ^Type = nil) -> Operand {
	return single_value(c, check_expression(c, scope, expression, hint))
}

@(private)
single_value :: proc(c: ^Program, operand: Operand) -> Operand {
	#partial switch operand.mode {
	case .Optional_Ok:
		single := operand
		single.mode = .Value
		if tuple, is_tuple := exact_variant(operand.type, Tuple); is_tuple {
			single.type = tuple.types[0] if len(tuple.types) > 0 else nil
		}
		return single
	case .Value:
		tuple, is_tuple := exact_variant(operand.type, Tuple)
		if is_tuple {
			return {mode = .Value, type = tuple.types[0], symbol = operand.symbol} if len(tuple.types) > 0 else {mode = .No_Value}
		}
	}
	return operand
}

@(private)
check_expression :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr, hint: ^Type = nil) -> Operand {
	if expression == nil || !begin_step(c) {
		return INVALID
	}
	defer end_step(c)
	previous := c.owner
	c.owner = scope.owner
	defer c.owner = previous
	operand := check_node(c, scope, expression, hint)
	record(c, scope, expression, operand, hint)
	return operand
}

@(private = "file")
check_node :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr, hint: ^Type) -> Operand {
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return operand_of_symbol(c, find_name(c, scope, node.name, node.pos.offset))
	case ^ast.Implicit:
		return {mode = .Variable, type = runtime_type(c, "Context")}
	case ^ast.Undef:
		return {mode = .Value, type = basic(.Untyped_Uninit)}
	case ^ast.Basic_Lit:
		return check_literal(c, node)
	case ^ast.Basic_Directive:
		return check_directive(c, scope, node)
	case ^ast.Proc_Lit:
		return {mode = .Value, type = resolve_procedure_type(c, scope, node.type, nil)}
	case ^ast.Comp_Lit:
		return check_compound_literal(c, scope, node, hint)
	case ^ast.Tag_Expr:
		if type, is_type := check_type_node(c, scope, node); is_type {
			return {mode = .Type, type = type}
		}
		return check_expression(c, scope, node.expr, hint)
	case ^ast.Unary_Expr:
		return check_unary(c, scope, node, hint)
	case ^ast.Binary_Expr:
		return check_binary(c, scope, node, hint)
	case ^ast.Paren_Expr:
		return check_expression(c, scope, node.expr, hint)
	case ^ast.Selector_Expr:
		return check_selector(c, scope, node)
	case ^ast.Implicit_Selector_Expr:
		return check_implicit_selector(c, scope, node, hint)
	case ^ast.Selector_Call_Expr:
		return check_selector_call(c, scope, node, hint)
	case ^ast.Call_Expr:
		return check_call(c, scope, node, hint)
	case ^ast.Index_Expr:
		return check_index(c, scope, node)
	case ^ast.Matrix_Index_Expr:
		check_value(c, scope, node.row_index)
		check_value(c, scope, node.column_index)
		return {mode = .Variable, type = element_of(check_value(c, scope, node.expr).type)}
	case ^ast.Slice_Expr:
		return check_slice(c, scope, node)
	case ^ast.Deref_Expr:
		operand := check_value(c, scope, node.expr)
		return {mode = .Variable, type = dereferenced(operand.type)} if operand.type != nil else INVALID
	case ^ast.Field_Value:
		return check_expression(c, scope, node.value, hint)
	case ^ast.Ternary_If_Expr:
		check_value(c, scope, node.cond, basic(.Bool))
		return check_ternary(c, scope, node.x, node.y, hint)
	case ^ast.Ternary_When_Expr:
		if condition, is_constant := check_value(c, scope, node.cond).value.(bool); is_constant {
			return check_expression(c, scope, node.x if condition else node.y, hint)
		}
		return check_ternary(c, scope, node.x, node.y, hint)
	case ^ast.Or_Else_Expr:
		left := without_success(c, check_expression(c, scope, node.x, hint))
		right := check_value(c, scope, node.y, hint if hint != nil else left.type)
		return {mode = .Value, type = left.type if is_known(left.type) else right.type}
	case ^ast.Or_Return_Expr:
		return without_success(c, check_expression(c, scope, node.expr, hint))
	case ^ast.Or_Branch_Expr:
		if node.label != nil {
			record_label(c, scope, node.label)
		}
		return without_success(c, check_expression(c, scope, node.expr, hint))
	case ^ast.Type_Assertion:
		return check_type_assertion(c, scope, node, hint)
	case ^ast.Type_Cast:
		target := resolve_type(c, scope, node.type)
		operand := check_value(c, scope, node.expr, target)
		if operand.mode == .Constant && node.tok.kind == .Cast && is(target, Basic) || operand.mode == .Constant && is(target, Enum) {
			return {mode = .Constant, type = target, value = convert_constant(c, operand.value, target)}
		}
		if bits, is_whole := operand.value.(i128); is_whole && node.tok.kind == .Transmute && holds_bits(operand.type) && holds_bits(target) {
			return {mode = .Constant, type = target, value = truncated(c, bits, target)}
		}
		return {mode = .Value, type = target}
	case ^ast.Auto_Cast:
		operand := check_value(c, scope, node.expr, hint)
		target := hint if hint != nil else operand.type
		if operand.mode == .Constant && (is(target, Basic) || is(target, Enum)) {
			return {mode = .Constant, type = target, value = convert_constant(c, operand.value, target)}
		}
		return {mode = .Value, type = target}
	case ^ast.Proc_Group:
		for argument in node.args {
			check_expression(c, scope, argument)
		}
		return {mode = .Group, symbol = nil}
	case ^ast.Asm_Template:
		return {mode = .Value, type = resolve_procedure_type(c, scope, node.type, nil)}
	case ^ast.Ellipsis:
		return check_expression(c, scope, node.expr, hint)
	}
	if type, is_type := check_type_node(c, scope, expression); is_type {
		return {mode = .Type, type = type}
	}
	return INVALID
}

@(private = "file")
holds_bits :: proc(type: ^Type) -> bool {
	return is(base_type(type), Bit_Set) || .Integer in families_of(type)
}

@(private)
operand_of_symbol :: proc(c: ^Program, symbol: ^Symbol) -> Operand {
	if symbol == nil {
		return INVALID
	}
	resolve_symbol(c, symbol)
	switch symbol.kind {
	case .Constant:
		return {mode = .Constant, type = symbol.type, value = symbol.value, symbol = symbol}
	case .Variable, .Parameter, .Field:
		return {mode = .Variable, type = symbol.type, symbol = symbol}
	case .Type:
		return {mode = .Type, type = symbol.type, symbol = symbol}
	case .Procedure, .Asm:
		return {mode = .Value, type = symbol.type, symbol = symbol}
	case .Group:
		return {mode = .Group, symbol = symbol}
	case .Builtin:
		return {mode = .Builtin, symbol = symbol}
	case .Import, .Library:
		return {mode = .Import, symbol = symbol}
	case .Nil:
		return {mode = .Value, type = basic(.Untyped_Nil), symbol = symbol}
	case .Label:
		return {mode = .Label, symbol = symbol}
	case .Invalid:
	}
	return INVALID
}

@(private)
runtime_type :: proc(c: ^Program, name: string) -> ^Type {
	symbol := find_package_symbol(c, runtime_package(c), name)
	return type_of_symbol(c, symbol) if symbol != nil else nil
}

@(private = "file")
check_literal :: proc(c: ^Program, node: ^ast.Basic_Lit) -> Operand {
	#partial switch node.tok.kind {
	case .Integer:
		return {mode = .Constant, type = basic(.Untyped_Integer), value = parse_integer(node.tok.text)}
	case .Float:
		return {mode = .Constant, type = basic(.Untyped_Float), value = parse_float(node.tok.text)}
	case .Imag:
		last := node.tok.text[len(node.tok.text) - 1]
		return {mode = .Constant, type = basic(.Untyped_Complex if last == 'i' else .Untyped_Quaternion)}
	case .Rune:
		return {mode = .Constant, type = basic(.Untyped_Rune), value = parse_rune(node.tok.text)}
	case .String:
		return {mode = .Constant, type = basic(.Untyped_String), value = parse_text(c, node.tok.text)}
	}
	return INVALID
}

@(private = "file")
check_directive :: proc(c: ^Program, scope: ^Scope, node: ^ast.Basic_Directive) -> Operand {
	switch node.name {
	case "file", "directory", "procedure":
		return {mode = .Constant, type = basic(.Untyped_String), value = scope.name if node.name == "procedure" else file_of(scope).path}
	case "line":
		return {mode = .Constant, type = basic(.Untyped_Integer), value = i128(node.pos.line)}
	case "caller_location", "branch_location":
		return {mode = .Value, type = runtime_type(c, "Source_Code_Location")}
	case "caller_expression":
		return {mode = .Value, type = basic(.String)}
	}
	return INVALID
}

@(private)
without_success :: proc(c: ^Program, operand: Operand) -> Operand {
	if operand.type == nil {
		return operand
	}
	if operand.mode == .Optional_Ok {
		tuple, is_tuple := operand.type.variant.(Tuple)
		return {mode = .Value, type = tuple.types[0] if is_tuple && len(tuple.types) > 0 else operand.type}
	}
	tuple, is_tuple := operand.type.variant.(Tuple)
	if !is_tuple {
		return {mode = .No_Value}
	}
	kept := tuple.types[:max(len(tuple.types) - 1, 0)]
	switch len(kept) {
	case 0:
		return {mode = .No_Value}
	case 1:
		return {mode = .Value, type = kept[0]}
	}
	return {mode = .Value, type = tuple_of(c, ..kept)}
}

@(private)
unpacked_value :: proc(c: ^Program, scope: ^Scope, values: []^ast.Expr, index, count: int, hint: ^Type = nil) -> Operand {
	position := 0
	for value, i in values {
		if len(values) == count {
			if i == index {
				return check_value(c, scope, value, hint)
			}
			continue
		}
		operand := check_expression(c, scope, value, hint)
		types := result_types(c, operand)
		if index < position + len(types) {
			selected := types[index - position]
			return {mode = .Value, type = selected}
		}
		position += len(types)
	}
	return INVALID
}

@(private)
result_types :: proc(c: ^Program, operand: Operand) -> []^Type {
	if operand.type != nil {
		if tuple, is_tuple := operand.type.variant.(Tuple); is_tuple {
			return tuple.types
		}
	}
	if operand.mode == .Optional_Ok {
		return tuple_of(c, operand.type, basic(.Bool)).variant.(Tuple).types
	}
	if operand.mode == .No_Value || operand.mode == .Invalid && operand.type == nil {
		return {}
	}
	return tuple_of(c, operand.type).variant.(Tuple).types
}

@(private = "file")
check_ternary :: proc(c: ^Program, scope: ^Scope, x, y: ^ast.Expr, hint: ^Type) -> Operand {
	left := check_value(c, scope, x, hint)
	right := check_value(c, scope, y, hint if hint != nil else left.type)
	if left.mode == .Type {
		return left
	}
	if !is_known(left.type) && is_known(right.type) {
		left = check_value(c, scope, x, right.type)
	}
	if is_basic(left.type, .Untyped_Nil) || is_untyped(left.type) && !is_untyped(right.type) && is_known(right.type) {
		return {mode = .Value, type = right.type}
	}
	if is_untyped(left.type) && is_untyped(right.type) {
		return {mode = .Value, type = wider_untyped(left.type, right.type)}
	}
	return {mode = .Value, type = left.type}
}

@(private)
wider_untyped :: proc(a, b: ^Type) -> ^Type {
	rank :: proc(kind: Basic_Kind) -> int {
		#partial switch kind {
		case .Untyped_Integer:
			return 1
		case .Untyped_Rune:
			return 2
		case .Untyped_Float:
			return 3
		case .Untyped_Complex:
			return 4
		case .Untyped_Quaternion:
			return 5
		}
		return 0
	}
	return b if rank(basic_kind_of(b)) > rank(basic_kind_of(a)) else a
}

@(private = "file")
check_unary :: proc(c: ^Program, scope: ^Scope, node: ^ast.Unary_Expr, hint: ^Type) -> Operand {
	#partial switch node.op.kind {
	case .And:
		pointer := variant_of(hint, Pointer)
		operand := check_expression(c, scope, node.expr, pointer.element if pointer != nil else nil)
		if operand.mode == .Optional_Ok {
			assertion, is_assertion := ast.unparen_expr(node.expr).derived.(^ast.Type_Assertion)
			if is_assertion || is_map_index(c, scope, node.expr) {
				_ = assertion
				return {mode = .Optional_Ok, type = pointer_to(c, operand.type)}
			}
		}
		operand = single_value(c, operand)
		if operand.type == nil {
			return INVALID
		}
		if index, is_index := ast.unparen_expr(node.expr).derived.(^ast.Index_Expr); is_index {
			indexed := dereferenced(recorded_type(c, scope, index.expr))
			if is(indexed, Soa) {
				return {mode = .Value, type = create_type(c, Soa_Pointer{indexed})}
			}
		}
		return {mode = .Value, type = pointer_to(c, default_type(operand.type))}
	}
	operand := check_value(c, scope, node.expr, hint)
	#partial switch node.op.kind {
	case .Not:
		if value, is_constant := operand.value.(bool); is_constant {
			return {mode = .Constant, type = operand.type, value = !value}
		}
	case .Add, .Sub, .Xor:
		if set := variant_of(operand.type, Bit_Set); set != nil {
			if bits, is_constant := operand.value.(i128); is_constant {
				return {mode = .Constant, type = operand.type, value = complement_of_set(c, set, bits)}
			}
		} else if operand.mode == .Constant {
			return {mode = .Constant, type = operand.type, value = fold_unary(c, node.op.kind, operand.value, operand.type)}
		}
	}
	return {mode = .Value, type = operand.type}
}

@(private = "file")
is_map_index :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr) -> bool {
	index, is_index := ast.unparen_expr(expression).derived.(^ast.Index_Expr)
	return is_index && is(dereferenced(recorded_type(c, scope, index.expr)), Map)
}

@(private)
recorded_type :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr) -> ^Type {
	if !scope.is_instance {
		if known, is_known := scope.file.package_.memo[expression]; is_known {
			return single_value(c, operand_of_finding(known)).type
		}
	}
	return check_value(c, scope, expression).type
}

@(private)
is_comparison :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq:
		return true
	}
	return false
}

@(private = "file")
check_binary :: proc(c: ^Program, scope: ^Scope, node: ^ast.Binary_Expr, hint: ^Type) -> Operand {
	chain := make([dynamic]^ast.Binary_Expr, 0, 8, context.temp_allocator)
	append(&chain, node)
	for {
		inner := chain[len(chain) - 1].left.derived.(^ast.Binary_Expr) or_break
		append(&chain, inner)
	}
	first := chain[len(chain) - 1]
	left := check_value(c, scope, first.left, operand_hint(first.op.kind, hint))
	#reverse for link, i in chain {
		left = check_binary_link(c, scope, link, left, hint)
		if i > 0 {
			record(c, scope, link, left, hint)
		}
	}
	return left
}

@(private = "file")
operand_hint :: proc(kind: tokenizer.Token_Kind, hint: ^Type) -> ^Type {
	#partial switch kind {
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq, .In, .Not_In:
		return nil
	}
	return hint
}

@(private = "file")
check_binary_link :: proc(c: ^Program, scope: ^Scope, node: ^ast.Binary_Expr, given_left: Operand, hint: ^Type) -> Operand {
	left := given_left
	#partial switch node.op.kind {
	case .In, .Not_In:
		right := check_value(c, scope, node.right)
		set := variant_of(dereferenced(right.type), Bit_Set)
		if set != nil {
			element := check_value(c, scope, node.left, set.element)
			bits, is_known_set := right.value.(i128)
			if bit, is_inside := bit_in_set(c, set, element.value); is_inside && is_known_set && right.mode == .Constant {
				return {mode = .Constant, type = basic(.Untyped_Bool), value = (bits & bit != 0) == (node.op.kind == .In)}
			}
		} else if table := variant_of(dereferenced(right.type), Map); table != nil {
			check_value(c, scope, node.left, table.key)
		}
		return {mode = .Value, type = basic(.Untyped_Bool)}
	case .Shl, .Shr:
		right := check_value(c, scope, node.right)
		if left.mode == .Constant && right.mode == .Constant {
			return {mode = .Constant, type = left.type, value = fold_binary(node.op.kind, left.value, right.value, left.type)}
		}
		if is_untyped(left.type) && hint != nil {
			return {mode = .Value, type = hint}
		}
		return {mode = .Value, type = left.type}
	case .Where:
		check_value(c, scope, node.right)
		return left
	case .Cmp_And, .Cmp_Or:
		right := check_value(c, scope, node.right, hint)
		if a, is_left := left.value.(bool); is_left {
			if a == (node.op.kind == .Cmp_Or) {
				return {mode = .Constant, type = left.type, value = a}
			}
			if b, is_right := right.value.(bool); is_right {
				return {mode = .Constant, type = left.type, value = b}
			}
		}
		return {mode = .Value, type = right.type if is_untyped(left.type) else left.type}
	}

	is_compared := is_comparison(node.op.kind)
	right := check_value(c, scope, node.right, left.type if is_known(left.type) && (is_compared || !is_untyped(left.type)) && !is(left.type, Matrix) else hint)
	if !is_known(left.type) && is_known(right.type) {
		left = check_value(c, scope, node.left, right.type)
	}
	#partial switch node.op.kind {
	case .Ellipsis, .Range_Half, .Range_Full:
		return {mode = .Value, type = combined_type(c, left, right, node.op.kind)}
	}
	if left.mode == .Type || right.mode == .Type {
		if is_compared && left.mode == .Type && right.mode == .Type {
			if is_generic(left.type) || is_generic(right.type) {
				return {mode = .Constant, type = basic(.Untyped_Bool)}
			}
			same := are_identical(c, left.type, right.type)
			return {mode = .Constant, type = basic(.Untyped_Bool), value = same == (node.op.kind == .Cmp_Eq)}
		}
	}
	if is_compared {
		if left.mode == .Constant && right.mode == .Constant && left.value != nil && right.value != nil {
			return {mode = .Constant, type = basic(.Untyped_Bool), value = fold(c, node.op.kind, left.value, right.value, left.type)}
		}
		return {mode = .Value, type = basic(.Untyped_Bool)}
	}
	type := combined_type(c, left, right, node.op.kind)
	if left.mode == .Constant && right.mode == .Constant {
		return {mode = .Constant, type = type, value = fold(c, node.op.kind, left.value, right.value, type)}
	}
	return {mode = .Value, type = type}
}

@(private = "file")
MAX_CONSTANT_TEXT :: 64 * mem.Kilobyte

@(private = "file")
fold :: proc(c: ^Program, kind: tokenizer.Token_Kind, left, right: Value, type: ^Type) -> Value {
	if is(base_type(type), Bit_Set) {
		a, is_left := left.(i128)
		b, is_right := right.(i128)
		return fold_sets(kind, a, b) if is_left && is_right else nil
	}
	a, is_left_text := left.(string)
	b, is_right_text := right.(string)
	if is_left_text && is_right_text && kind == .Add {
		return strings.concatenate({a, b}, c.owner.allocator) if len(a) + len(b) <= MAX_CONSTANT_TEXT else nil
	}
	return fold_binary(kind, left, right, type)
}

@(private = "file")
combined_type :: proc(c: ^Program, left, right: Operand, kind: tokenizer.Token_Kind) -> ^Type {
	if !is_known(left.type) {
		return right.type if !is_untyped(right.type) else nil
	}
	if !is_known(right.type) {
		return left.type if !is_untyped(left.type) else nil
	}
	if is_untyped(left.type) && is_untyped(right.type) {
		return wider_untyped(left.type, right.type)
	}
	if is_untyped(left.type) {
		return right.type
	}
	if is_untyped(right.type) {
		return left.type
	}
	if kind == .Mul {
		if product := matrix_product(c, left.type, right.type); product != nil {
			return product
		}
	}
	if is_array_like(right.type) && !is_array_like(left.type) {
		return right.type
	}
	return left.type
}

@(private)
is_array_like :: proc(type: ^Type) -> bool {
	base := base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case Array, Enumerated_Array, Matrix:
		return true
	}
	return false
}

@(private = "file")
matrix_product :: proc(c: ^Program, left, right: ^Type) -> ^Type {
	a, b := variant_of(left, Matrix), variant_of(right, Matrix)
	if a != nil && b != nil {
		if a.rows == b.rows && a.columns == b.columns && a.rows == a.columns {
			return left
		}
		return create_type(c, Matrix{element = a.element, rows = a.rows, columns = b.columns, generic_rows = a.generic_rows, generic_columns = b.generic_columns, is_row_major = a.is_row_major})
	}
	if a != nil {
		if vector := variant_of(right, Array); vector != nil {
			if a.rows == a.columns && a.generic_rows == nil {
				return right
			}
			return create_type(c, Matrix{element = a.element, rows = a.rows, columns = 1, generic_rows = a.generic_rows, is_row_major = a.is_row_major})
		}
		return left
	}
	if b != nil {
		if vector := variant_of(left, Array); vector != nil {
			if b.rows == b.columns && b.generic_rows == nil {
				return left
			}
			return create_type(c, Matrix{element = b.element, rows = 1, columns = b.columns, generic_columns = b.generic_columns, is_row_major = b.is_row_major})
		}
		return right
	}
	return nil
}

@(private = "file")
check_index :: proc(c: ^Program, scope: ^Scope, node: ^ast.Index_Expr) -> Operand {
	operand := check_expression(c, scope, node.expr)
	if operand.mode == .Type {
		return check_generic_call(c, scope, operand, {node.index})
	}
	operand = single_value(c, operand)
	base := base_type(dereferenced(operand.type))
	if base == nil {
		check_value(c, scope, node.index)
		return INVALID
	}
	#partial switch variant in base.variant {
	case Map:
		check_value(c, scope, node.index, variant.key)
		return {mode = .Optional_Ok, type = variant.value}
	case Enumerated_Array:
		check_value(c, scope, node.index, variant.index)
		return {mode = .Variable, type = variant.element}
	case Basic:
		check_value(c, scope, node.index)
		if .String in variant.families {
			return {mode = .Value, type = basic(.U16 if variant.kind == .String16 || variant.kind == .Cstring16 else .U8)}
		}
		return INVALID
	case Matrix:
		check_value(c, scope, node.index)
		return {mode = .Variable, type = create_type(c, Array{element = variant.element, count = variant.rows, generic_count = variant.generic_rows})}
	}
	check_value(c, scope, node.index)
	return {mode = .Variable, type = element_of(base)}
}

@(private = "file")
check_slice :: proc(c: ^Program, scope: ^Scope, node: ^ast.Slice_Expr) -> Operand {
	operand := check_value(c, scope, node.expr)
	type := dereferenced(operand.type)
	base := base_type(type)
	index_hint: ^Type
	if enumerated := variant_of(type, Enumerated_Array); enumerated != nil {
		index_hint = enumerated.index
	}
	check_value(c, scope, node.low, index_hint)
	check_value(c, scope, node.high, index_hint)
	if base == nil {
		return INVALID
	}
	#partial switch variant in base.variant {
	case Basic:
		if is_untyped(base) {
			return {mode = .Value, type = basic(.String)}
		}
		return {mode = .Value, type = type}
	case Slice:
		return {mode = .Value, type = type}
	case Multi_Pointer:
		return {mode = .Value, type = slice_of(c, variant.element) if node.high != nil else type}
	case Soa:
		return {mode = .Value, type = create_type(c, Soa{kind = .Slice, element = variant.element})}
	}
	return {mode = .Value, type = slice_of(c, element_of(base))}
}

@(private = "file")
check_type_assertion :: proc(c: ^Program, scope: ^Scope, node: ^ast.Type_Assertion, hint: ^Type) -> Operand {
	operand := check_value(c, scope, node.expr)
	if node.type == nil {
		return INVALID
	}
	if is_inferred_count(node.type) {
		found := variant_of(dereferenced(operand.type), Union)
		if found == nil {
			return {mode = .Optional_Ok, type = hint}
		}
		variants := variants_of(c, found)
		if len(variants) == 1 {
			return {mode = .Optional_Ok, type = variants[0]}
		}
		return {mode = .Optional_Ok, type = hint}
	}
	return {mode = .Optional_Ok, type = resolve_type(c, scope, node.type)}
}

@(private)
record_label :: proc(c: ^Program, scope: ^Scope, label: ^ast.Expr) {
	ident, is_ident := ident_of(label)
	if !is_ident {
		return
	}
	for current := scope; current != nil && current.kind != .File; current = current.parent {
		for symbol in current.symbols {
			if symbol.kind == .Label && symbol.name == ident.name {
				record(c, scope, ident, {mode = .Label, symbol = symbol}, nil)
				return
			}
		}
	}
}
