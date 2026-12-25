package sema

import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

Builtin :: enum u8 {
	None,
	Len,
	Cap,
	Size_Of,
	Align_Of,
	Offset_Of,
	Offset_Of_Selector,
	Offset_Of_Member,
	Offset_Of_By_String,
	Type_Of,
	Type_Info_Of,
	Typeid_Of,
	Swizzle,
	Complex,
	Quaternion,
	Real,
	Imag,
	Jmag,
	Kmag,
	Conj,
	Expand_Values,
	Compress_Values,
	Min,
	Max,
	Abs,
	Clamp,
	Soa_Zip,
	Soa_Unzip,
	Unreachable,
	Raw_Data,
	Intrinsic,
}

@(private, rodata)
BUILTIN_NAMES := [Builtin]string {
	.None                = "",
	.Len                 = "len",
	.Cap                 = "cap",
	.Size_Of             = "size_of",
	.Align_Of            = "align_of",
	.Offset_Of           = "offset_of",
	.Offset_Of_Selector  = "offset_of_selector",
	.Offset_Of_Member    = "offset_of_member",
	.Offset_Of_By_String = "offset_of_by_string",
	.Type_Of             = "type_of",
	.Type_Info_Of        = "type_info_of",
	.Typeid_Of           = "typeid_of",
	.Swizzle             = "swizzle",
	.Complex             = "complex",
	.Quaternion          = "quaternion",
	.Real                = "real",
	.Imag                = "imag",
	.Jmag                = "jmag",
	.Kmag                = "kmag",
	.Conj                = "conj",
	.Expand_Values       = "expand_values",
	.Compress_Values     = "compress_values",
	.Min                 = "min",
	.Max                 = "max",
	.Abs                 = "abs",
	.Clamp               = "clamp",
	.Soa_Zip             = "soa_zip",
	.Soa_Unzip           = "soa_unzip",
	.Unreachable         = "unreachable",
	.Raw_Data            = "raw_data",
	.Intrinsic           = "",
}

@(private)
operand_of_intrinsic :: proc(c: ^Program, name: string, documented: ^Symbol) -> Operand {
	if documented == nil || strings.has_prefix(name, "simd_approx_") {
		return operand_of_undocumented(c, name)
	}
	resolve_symbol(c, documented)
	if documented.kind == .Type || documented.kind == .Constant && documented.type != nil {
		return operand_of_symbol(c, documented)
	}
	if documented.kind != .Builtin {
		documented.kind = .Builtin
		documented.builtin = .Intrinsic
	}
	return {mode = .Builtin, symbol = documented}
}

@(private = "file")
operand_of_undocumented :: proc(c: ^Program, name: string) -> Operand {
	switch name {
	case "objc_send", "simd_approx_recip", "simd_approx_recip_sqrt":
	case:
		return INVALID
	}
	package_ := intrinsics_package(c)
	symbol := package_.names[name]
	if symbol == nil || symbol.builtin != .Intrinsic {
		symbol = new_clone(Symbol{name = clone_string(name, package_.allocator), kind = .Builtin, builtin = .Intrinsic, state = .Resolved}, package_.allocator)
		package_.names[symbol.name] = symbol
	}
	return {mode = .Builtin, symbol = symbol}
}

@(private)
check_builtin_call :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, symbol: ^Symbol, hint: ^Type) -> Operand {
	builtin := unaliased(symbol)
	if builtin == nil {
		return INVALID
	}
	#partial switch builtin.builtin {
	case .Offset_Of, .Offset_Of_Member:
		return check_offset_of(c, scope, node)
	case .Compress_Values:
		return check_compress_values(c, scope, node, hint)
	case .Swizzle, .Min, .Max, .Abs, .Clamp, .Complex, .Quaternion:
	case .Intrinsic:
		return check_intrinsic_call(c, scope, node, builtin, hint)
	}

	operands := make([dynamic]Operand, 0, len(node.args), context.temp_allocator)
	for argument, i in node.args {
		is_later := builtin.builtin >= .Min && builtin.builtin <= .Clamp && i > 0
		append(&operands, check_value(c, scope, argument, operands[0].type if is_later && !is_untyped(operands[0].type) else hint if builtin.builtin >= .Min && builtin.builtin <= .Clamp else nil))
	}
	first := operands[0] if len(operands) > 0 else INVALID
	switch builtin.builtin {
	case .Len, .Cap:
		if value, is_constant := constant_length(first); is_constant {
			return {mode = .Constant, type = basic(.Untyped_Integer), value = value}
		}
		return {mode = .Value, type = basic(.Int)}
	case .Size_Of:
		size, is_known_size := size_of_type(c, first.type)
		return {mode = .Constant, type = basic(.Untyped_Integer), value = i128(size) if is_known_size else nil}
	case .Align_Of:
		alignment, is_known_size := align_of_type(c, first.type)
		return {mode = .Constant, type = basic(.Untyped_Integer), value = i128(alignment) if is_known_size else nil}
	case .Offset_Of_Selector, .Offset_Of_By_String:
		return {mode = .Constant, type = basic(.Uintptr)}
	case .Type_Of:
		return {mode = .Type, type = first.type}
	case .Type_Info_Of:
		return {mode = .Value, type = pointer_to(c, runtime_type(c, "Type_Info"))}
	case .Typeid_Of:
		return {mode = .Value, type = basic(.Typeid), value = first.type}
	case .Swizzle:
		count := i64(max(len(operands) - 1, 0))
		array := variant_of(first.type, Array)
		if array == nil {
			return first
		}
		if array.count == count {
			return {mode = .Value, type = first.type}
		}
		return {mode = .Value, type = create_type(c, Array{element = array.element, count = count, is_simd = array.is_simd})}
	case .Complex:
		return check_complex(operands[:], hint, {.F16 = .Complex32, .F32 = .Complex64, .F64 = .Complex128}, .Complex128)
	case .Quaternion:
		return check_complex(operands[:], hint, {.F16 = .Quaternion64, .F32 = .Quaternion128, .F64 = .Quaternion256}, .Quaternion256)
	case .Real, .Imag, .Jmag, .Kmag:
		return {mode = .Value, type = component_float(basic_kind_of(base_type(first.type)))}
	case .Conj:
		return {mode = .Value, type = first.type}
	case .Expand_Values:
		return expand_values_of(c, first.type)
	case .Min, .Max, .Abs, .Clamp:
		return check_extremum(c, builtin.builtin, operands[:])
	case .Soa_Zip:
		return {mode = .Value, type = zipped_type(c, node, operands[:])}
	case .Soa_Unzip:
		return unzipped_types(c, first.type)
	case .Unreachable:
		return {mode = .No_Value}
	case .Raw_Data:
		return {mode = .Value, type = raw_data_type(c, first.type)}
	case .None, .Offset_Of, .Offset_Of_Member, .Compress_Values, .Intrinsic:
	}
	return INVALID
}

@(private = "file")
constant_length :: proc(operand: Operand) -> (length: i128, ok: bool) {
	if text, is_text := operand.value.(string); is_text && operand.mode == .Constant {
		return i128(len(text)), true
	}
	base := base_type(dereferenced(operand.type))
	if base == nil {
		return
	}
	#partial switch variant in base.variant {
	case Array:
		return i128(variant.count), variant.generic_count == nil
	case Enumerated_Array:
		if enumeration := variant_of(variant.index, Enum); enumeration != nil {
			return i128(len(enumeration.values)), true
		}
	case Enum:
		return i128(len(variant.values)), true
	}
	return
}

@(private = "file")
check_offset_of :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr) -> Operand {
	if len(node.args) == 0 {
		return INVALID
	}
	operand := check_value(c, scope, node.args[0])
	if len(node.args) < 2 {
		return {mode = .Constant, type = basic(.Uintptr)}
	}
	name, is_name := node.args[1].derived.(^ast.Ident)
	if !is_name {
		return {mode = .Constant, type = basic(.Uintptr)}
	}
	field := find_field(c, operand.type, name.name)
	if field != nil {
		record(c, scope, name, {mode = .Variable, type = type_of_symbol(c, field), symbol = field}, nil)
	}
	offset, is_known_offset := offset_of_field(c, operand.type, name.name)
	return {mode = .Constant, type = basic(.Uintptr), value = i128(offset) if is_known_offset else nil}
}

@(private = "file")
Float_Kind :: enum u8 {
	F16,
	F32,
	F64,
}

@(private = "file")
check_complex :: proc(operands: []Operand, hint: ^Type, kinds: [Float_Kind]Basic_Kind, default: Basic_Kind) -> Operand {
	for operand in operands {
		if operand.mode == .Constant {
			continue
		}
		#partial switch basic_kind_of(base_type(operand.type)) {
		case .F16:
			return {mode = .Value, type = basic(kinds[.F16])}
		case .F32:
			return {mode = .Value, type = basic(kinds[.F32])}
		case .F64:
			return {mode = .Value, type = basic(kinds[.F64])}
		}
	}
	if hint != nil && families_of(hint) & {.Complex, .Quaternion} != {} {
		return {mode = .Value, type = hint}
	}
	return {mode = .Constant, type = basic(.Untyped_Complex if default == .Complex128 else .Untyped_Quaternion)}
}

@(private)
expand_values_of :: proc(c: ^Program, type: ^Type) -> Operand {
	types := make([dynamic]^Type, 0, 8, context.temp_allocator)
	if array := variant_of(type, Array); array != nil {
		for _ in 0 ..< clamp(array.count, 0, 256) {
			append(&types, array.element)
		}
	}
	for field in fields_of(c, type) {
		append(&types, type_of_symbol(c, field))
	}
	if len(types) == 1 {
		return {mode = .Value, type = types[0]}
	}
	return {mode = .Value, type = tuple_of(c, ..types[:])}
}

@(private = "file")
check_compress_values :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, hint: ^Type) -> Operand {
	types := make([dynamic]^Type, 0, len(node.args), context.temp_allocator)
	starts_with_many, is_unknown := false, false
	for argument, i in node.args {
		operand := check_expression(c, scope, argument)
		if tuple, is_tuple := exact_variant(operand.type, Tuple); is_tuple && operand.mode == .Value {
			starts_with_many ||= i == 0
			is_unknown ||= len(tuple.types) == 0
			append(&types, ..tuple.types)
		} else {
			append(&types, single_value(c, operand).type)
		}
	}
	if hint != nil {
		return {mode = .Value, type = hint}
	}
	if len(types) == 0 || is_unknown || slice.contains(types[:], nil) {
		return INVALID
	}
	return compress_values_of(c, types[:], starts_with_many)
}

@(private = "file")
compress_values_of :: proc(c: ^Program, types: []^Type, starts_with_many: bool) -> Operand {
	if len(types) == 1 {
		return {mode = .Value, type = default_type(types[0])}
	}
	same := !starts_with_many
	for type in types[1:] {
		same &&= are_identical(c, types[0], type)
	}
	if same {
		return {mode = .Value, type = array_of(c, default_type(types[0]), i64(len(types)))}
	}
	fields := make([]^Symbol, len(types), c.owner.allocator)
	for type, i in types {
		field := new(Symbol, c.owner.allocator)
		field^ = {
			name  = fmt.aprintf("v%d", i, allocator = c.owner.allocator),
			kind  = .Field,
			state = .Resolved,
			type  = default_type(type),
		}
		fields[i] = field
	}
	return {mode = .Value, type = create_type(c, Struct{fields = fields})}
}

@(private = "file")
check_extremum :: proc(c: ^Program, builtin: Builtin, operands: []Operand) -> Operand {
	if len(operands) == 0 {
		return INVALID
	}
	if operands[0].mode == .Type {
		type := operands[0].type
		if (builtin == .Min || builtin == .Max) {
			return {mode = .Constant, type = type, value = extreme_value(c, type, builtin == .Max)}
		}
		return INVALID
	}
	best := operands[0]
	is_constant := true
	for operand in operands {
		is_constant &&= operand.mode == .Constant && operand.value != nil
	}
	for operand in operands[1:] {
		if is_untyped(best.type) && !is_untyped(operand.type) {
			best.type = operand.type
		} else if is_untyped(best.type) && is_untyped(operand.type) {
			best.type = wider_untyped(best.type, operand.type)
		}
	}
	if !is_constant {
		component := component_float(basic_kind_of(base_type(best.type))) if builtin == .Abs else nil
		return {mode = .Value, type = component if component != nil else best.type}
	}
	value := operands[0].value
	#partial switch builtin {
	case .Abs:
		if component := component_float(basic_kind_of(best.type)); component != nil {
			return {mode = .Value, type = component}
		}
		if is_negative, _ := fold_binary(.Lt, value, i128(0), best.type).(bool); is_negative {
			value = fold_unary(c, .Sub, value, best.type)
		}
	case .Min, .Max:
		for operand in operands[1:] {
			if is_better_value, _ := fold_binary(.Gt if builtin == .Max else .Lt, operand.value, value, best.type).(bool); is_better_value {
				value = operand.value
			}
		}
	case .Clamp:
		if len(operands) == 3 {
			if is_low, _ := fold_binary(.Lt, value, operands[1].value, best.type).(bool); is_low {
				value = operands[1].value
			} else if is_high, _ := fold_binary(.Gt, value, operands[2].value, best.type).(bool); is_high {
				value = operands[2].value
			}
		}
	}
	return {mode = .Constant, type = best.type, value = convert_constant(c, value, best.type)}
}

@(private = "file")
extreme_value :: proc(c: ^Program, type: ^Type, is_maximum: bool) -> Value {
	if enumeration := variant_of(type, Enum); enumeration != nil {
		best: Value
		for value in enumeration.values {
			resolve_symbol(c, value)
			is_better, _ := fold_binary(.Gt if is_maximum else .Lt, value.value, best, basic(.Int)).(bool)
			if best == nil || is_better {
				best = value.value
			}
		}
		return best
	}
	families := families_of(type)
	size, _ := size_of_type(c, type)
	if .Integer not_in families || size == 0 || size >= 16 {
		return nil
	}
	bits := uint(size * 8)
	if .Unsigned in families {
		return i128(1) << bits - 1 if is_maximum else i128(0)
	}
	return i128(1) << (bits - 1) - 1 if is_maximum else -(i128(1) << (bits - 1))
}

@(private = "file")
zipped_type :: proc(c: ^Program, node: ^ast.Call_Expr, operands: []Operand) -> ^Type {
	fields := make([]^Symbol, len(operands), c.owner.allocator)
	for operand, i in operands {
		fields[i] = new(Symbol, c.owner.allocator)
		fields[i]^ = {name = "_", kind = .Field, state = .Resolved, type = element_of(operand.type)}
		if pair, is_pair := node.args[i].derived.(^ast.Field_Value); is_pair {
			if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
				fields[i].name = ident.name
			}
		}
	}
	return create_type(c, Soa{kind = .Slice, element = create_type(c, Struct{fields = fields})})
}

@(private = "file")
unzipped_types :: proc(c: ^Program, type: ^Type) -> Operand {
	soa := variant_of(type, Soa)
	if soa == nil {
		return INVALID
	}
	types := make([dynamic]^Type, 0, 8, context.temp_allocator)
	for field in fields_of(c, soa.element) {
		append(&types, slice_of(c, type_of_symbol(c, field)))
	}
	return {mode = .Value, type = tuple_of(c, ..types[:])}
}

@(private = "file")
raw_data_type :: proc(c: ^Program, type: ^Type) -> ^Type {
	base := base_type(dereferenced(type))
	if base == nil {
		return nil
	}
	if found, is_basic_type := base.variant.(Basic); is_basic_type {
		return create_type(c, Multi_Pointer{basic(.U16 if found.kind == .String16 || found.kind == .Cstring16 else .U8)})
	}
	if array, is_array := base.variant.(Array); is_array && array.is_simd {
		return create_type(c, Multi_Pointer{array.element})
	}
	return create_type(c, Multi_Pointer{element_of(base)})
}

@(private = "file")
check_intrinsic_call :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, symbol: ^Symbol, hint: ^Type) -> Operand {
	operands := make([dynamic]Operand, 0, len(node.args), context.temp_allocator)
	procedure := variant_of(symbol.type, Procedure)
	for argument, i in node.args {
		expected: ^Type
		if procedure != nil && i < len(procedure.parameters) {
			expected = type_of_symbol(c, procedure.parameters[i])
			if is_generic(expected) {
				expected = nil
			}
		}
		if expected == nil && len(operands) > 0 && is_shaped_by_hint(argument) {
			expected = dereferenced(operands[0].type)
		}
		append(&operands, check_value(c, scope, argument, expected))
	}
	first := operands[0] if len(operands) > 0 else INVALID
	second := operands[1] if len(operands) > 1 else INVALID

	if strings.has_prefix(symbol.name, "type_") {
		return check_type_intrinsic(c, symbol, operands[:])
	}
	if strings.has_prefix(symbol.name, "simd_") {
		return check_simd_intrinsic(c, symbol.name, operands[:])
	}
	switch symbol.name {
	case "transpose":
		if found := variant_of(first.type, Matrix); found != nil {
			return {mode = .Value, type = create_type(c, Matrix{element = found.element, rows = found.columns, columns = found.rows, generic_rows = found.generic_columns, generic_columns = found.generic_rows})}
		}
		return first
	case "outer_product":
		a, b := variant_of(first.type, Array), variant_of(second.type, Array)
		if a != nil && b != nil {
			return {mode = .Value, type = create_type(c, Matrix{element = a.element, rows = a.count, columns = b.count, generic_rows = a.generic_count, generic_columns = b.generic_count})}
		}
		return INVALID
	case "matrix_flatten":
		if found := variant_of(first.type, Matrix); found != nil {
			generic := found.generic_rows if found.generic_rows != nil else found.generic_columns
			return {mode = .Value, type = create_type(c, Array{element = found.element, count = found.rows * found.columns, generic_count = generic})}
		}
		return INVALID
	case "expect", "likely", "unlikely", "hadamard_product", "concatenate", "procedure_of", "constant_log2", "constant_floor", "constant_trunc", "constant_ceil", "constant_round":
		if symbol.name == "constant_log2" {
			number, is_integer := first.value.(i128)
			if is_integer && number > 0 {
				log: i128
				for rest := number; rest > 1; rest /= 2 {
					log += 1
				}
				return {mode = .Constant, type = first.type, value = log}
			}
		}
		return {mode = .Value, type = first.type}
	case "soa_struct":
		return {mode = .Type, type = create_type(c, Soa{kind = .Fixed, element = second.type, count = constant_integer(first)})}
	case "constant_utf16_cstring":
		return {mode = .Value, type = create_type(c, Multi_Pointer{basic(.U16)})}
	case "atomic_type_is_lock_free":
		size, is_known_size := size_of_type(c, first.type)
		if !is_known_size {
			return {mode = .Constant, type = basic(.Untyped_Bool)}
		}
		return {mode = .Constant, type = basic(.Untyped_Bool), value = size <= 2 * pointer_size(c)}
	case "has_target_feature":
		features, is_constant := first.value.(string)
		if !is_constant {
			return {mode = .Constant, type = basic(.Untyped_Bool)}
		}
		return {mode = .Constant, type = basic(.Untyped_Bool), value = has_features(c, features)}
	case "is_package_imported":
		return {mode = .Constant, type = basic(.Untyped_Bool)}
	case "objc_send":
		return {mode = .Value, type = first.type}
	case "c_va_arg":
		return {mode = .Value, type = second.type}
	case "ptr_sub":
		return {mode = .Value, type = basic(.Int)}
	case "objc_find_selector", "objc_register_selector":
		return {mode = .Value, type = intrinsics_type(c, "objc_SEL")}
	case "objc_find_class", "objc_register_class":
		return {mode = .Value, type = intrinsics_type(c, "objc_Class")}
	}
	if procedure == nil {
		return {mode = .No_Value}
	}
	if len(operands) > 1 && is_untyped(first.type) && !is_untyped(second.type) && share_a_type(c, procedure) {
		operands[0].type = second.type
	}
	arguments := make([]Argument, len(operands), context.temp_allocator)
	for operand, i in operands {
		arguments[i] = {
			expression = node.args[i],
			operand    = operand,
		}
	}
	candidate := match_procedure(c, scope, symbol, symbol.type, arguments)
	return result_of_call(c, candidate.type)
}

@(private = "file")
share_a_type :: proc(c: ^Program, procedure: ^Procedure) -> bool {
	if len(procedure.parameters) < 2 {
		return false
	}
	type := type_of_symbol(c, procedure.parameters[0])
	return is_generic(type) && type == type_of_symbol(c, procedure.parameters[1])
}

@(private)
intrinsics_type :: proc(c: ^Program, name: string) -> ^Type {
	symbol := find_package_symbol(c, intrinsics_package(c), name)
	return type_of_symbol(c, symbol) if symbol != nil else nil
}

@(private = "file")
check_simd_intrinsic :: proc(c: ^Program, name: string, operands: []Operand) -> Operand {
	first := operands[0] if len(operands) > 0 else INVALID
	second := operands[1] if len(operands) > 1 else INVALID
	vector := variant_of(first.type, Array)
	value :: proc(type: ^Type) -> Operand {
		return {mode = .Value, type = type}
	}
	switch name {
	case "simd_lanes_eq", "simd_lanes_ne", "simd_lanes_lt", "simd_lanes_le", "simd_lanes_gt", "simd_lanes_ge", "simd_to_bits":
		return value(integer_lanes(c, vector, is_unsigned = true)) if vector != nil else INVALID
	case "simd_to_bits_signed":
		return value(integer_lanes(c, vector, is_unsigned = false)) if vector != nil else INVALID
	case "simd_reduce_any", "simd_reduce_all":
		return value(basic(.Bool))
	case "simd_extract":
		return value(element_of(first.type))
	case "simd_extract_lsbs", "simd_extract_msbs":
		if vector == nil {
			return INVALID
		}
		return value(create_type(c, Bit_Set{element = basic(.Int), is_range = true, lower = 0, upper = vector.count - 1}))
	case "simd_shuffle":
		if vector == nil {
			return INVALID
		}
		return value(create_type(c, Array{element = vector.element, count = i64(max(len(operands) - 2, 0)), is_simd = true}))
	case "simd_select", "simd_gather", "simd_masked_load", "simd_masked_expand_load":
		return value(second.type)
	case "simd_scatter", "simd_masked_store", "simd_masked_compress_store":
		return {mode = .No_Value}
	case "simd_sums_of_n", "simd_deinterleave":
		if vector == nil {
			return INVALID
		}
		count := max(constant_integer(second), 1)
		part := create_type(c, Array{element = vector.element, count = vector.count / count, is_simd = true})
		if name == "simd_sums_of_n" {
			return value(part)
		}
		parts := make([dynamic]^Type, 0, 8, context.temp_allocator)
		for _ in 0 ..< min(count, 64) {
			append(&parts, part)
		}
		return value(tuple_of(c, ..parts[:]))
	case "simd_interleave":
		if vector == nil {
			return INVALID
		}
		return value(create_type(c, Array{element = vector.element, count = vector.count * i64(len(operands)), is_simd = true}))
	}
	if strings.has_prefix(name, "simd_reduce_") {
		return value(element_of(first.type))
	}
	return value(first.type)
}

@(private = "file")
integer_lanes :: proc(c: ^Program, vector: ^Array, is_unsigned: bool) -> ^Type {
	size, _ := size_of_type(c, vector.element)
	kind := Basic_Kind.U8 if is_unsigned else .I8
	switch size {
	case 2:
		kind = .U16 if is_unsigned else .I16
	case 4:
		kind = .U32 if is_unsigned else .I32
	case 8:
		kind = .U64 if is_unsigned else .I64
	}
	return create_type(c, Array{element = basic(kind), count = vector.count, generic_count = vector.generic_count, is_simd = true})
}

@(private = "file")
check_type_intrinsic :: proc(c: ^Program, symbol: ^Symbol, operands: []Operand) -> Operand {
	first := operands[0] if len(operands) > 0 else INVALID
	second := operands[1] if len(operands) > 1 else INVALID
	type := first.type
	base := base_type(type)
	as_type :: proc(type: ^Type) -> Operand {
		return {mode = .Type, type = type}
	}
	switch symbol.name {
	case "type_base_type":
		return as_type(base)
	case "type_core_type":
		return as_type(core_type(type))
	case "type_elem_type":
		return as_type(elementary_type(type))
	case "type_field_type":
		name, _ := second.value.(string)
		field := find_field(c, type, name)
		return as_type(type_of_symbol(c, field)) if field != nil else INVALID
	case "type_union_tag_type":
		return as_type(basic(.U8))
	case "type_variant_type_of":
		if found := variant_of(type, Union); found != nil {
			variants := variants_of(c, found)
			index := constant_integer(second)
			if index >= 0 && index < i64(len(variants)) {
				return as_type(variants[index])
			}
		}
		return INVALID
	case "type_bit_set_elem_type":
		return as_type(element_of(type))
	case "type_bit_set_underlying_type":
		return as_type(underlying_type_of_set(c, type))
	case "type_proc_parameter_type", "type_proc_return_type":
		procedure := variant_of(type, Procedure)
		if procedure == nil {
			return INVALID
		}
		symbols := procedure.parameters if symbol.name == "type_proc_parameter_type" else procedure.results
		index := constant_integer(second)
		return as_type(type_of_symbol(c, symbols[index])) if index >= 0 && index < i64(len(symbols)) else INVALID
	case "type_polymorphic_record_parameter_value":
		named, is_named := exact_variant(type, Named)
		index := constant_integer(second)
		if !is_named || index < 0 || index >= i64(len(named.arguments)) {
			return INVALID
		}
		argument := named.arguments[index]
		if argument.value == nil {
			return as_type(argument.type)
		}
		return {mode = .Constant, type = argument.type, value = argument.value}
	case "type_integer_to_unsigned", "type_integer_to_signed":
		return as_type(with_signedness(base, symbol.name == "type_integer_to_unsigned"))
	case "type_merge":
		return as_type(merged_union(c, type, second.type))
	case "type_convert_variants_to_pointers":
		return as_type(type)
	case "type_canonical_name":
		return {mode = .Constant, type = basic(.Untyped_String)}
	}
	if value, is_predicate := type_predicate(c, symbol.name, type, second); is_predicate {
		return {mode = .Constant, type = basic(.Untyped_Bool), value = value}
	}
	if value, is_count := type_count(c, symbol.name, type, second); is_count {
		return {mode = .Constant, type = basic(.Untyped_Integer), value = value}
	}
	arguments := make([]Argument, len(operands), context.temp_allocator)
	for operand, i in operands {
		arguments[i].operand = operand
	}
	candidate := match_procedure(c, c.owner.files[0].scope, symbol, symbol.type, arguments)
	result := result_of_call(c, candidate.type)
	if is_basic(result.type, .Int) {
		return {mode = .Constant, type = basic(.Untyped_Integer)}
	}
	return result
}

@(private = "file")
with_signedness :: proc(type: ^Type, is_unsigned: bool) -> ^Type {
	#partial switch basic_kind_of(type) {
	case .I8, .U8:
		return basic(.U8 if is_unsigned else .I8)
	case .I16, .U16:
		return basic(.U16 if is_unsigned else .I16)
	case .I32, .U32:
		return basic(.U32 if is_unsigned else .I32)
	case .I64, .U64:
		return basic(.U64 if is_unsigned else .I64)
	case .I128, .U128:
		return basic(.U128 if is_unsigned else .I128)
	case .Int, .Uint:
		return basic(.Uint if is_unsigned else .Int)
	}
	return type
}

@(private)
elementary_type :: proc(type: ^Type) -> ^Type {
	base := base_type(type)
	if base == nil {
		return nil
	}
	#partial switch variant in base.variant {
	case Basic:
		if .Complex in variant.families || .Quaternion in variant.families {
			return component_float(variant.kind)
		}
		return type
	case Matrix, Multi_Pointer, Bit_Set, Soa:
		return type
	}
	element := element_of(base)
	return element if element != nil else type
}

@(private = "file")
type_count :: proc(c: ^Program, name: string, type: ^Type, second: Operand) -> (value: Value, is_count: bool) {
	switch name {
	case "type_union_variant_count":
		found := variant_of(type, Union)
		return i128(len(variants_of(c, found))) if found != nil else nil, true
	case "type_union_base_tag_value":
		found := variant_of(type, Union)
		return i128(0 if found.kind == .no_nil else 1) if found != nil else nil, true
	case "type_variant_index_of":
		if found := variant_of(type, Union); found != nil {
			for variant, i in variants_of(c, found) {
				if are_identical(c, variant, second.type) {
					return i128(i), true
				}
			}
		}
		return nil, true
	case "type_proc_parameter_count":
		found := variant_of(type, Procedure)
		return i128(len(found.parameters)) if found != nil else nil, true
	case "type_proc_return_count":
		found := variant_of(type, Procedure)
		return i128(len(found.results)) if found != nil else nil, true
	case "type_struct_field_count":
		return i128(len(fields_of(c, type))), true
	case "type_polymorphic_record_parameter_count":
		named, is_named := exact_variant(type, Named)
		return i128(len(named.arguments)) if is_named else i128(0), true
	}
	return
}

@(private = "file")
type_predicate :: proc(c: ^Program, name: string, type: ^Type, second: Operand) -> (value: Value, is_predicate: bool) {
	if type == nil || is_generic(type) {
		return nil, strings.has_prefix(name, "type_is_") || strings.has_prefix(name, "type_has_")
	}
	base := base_type(type)
	families := families_of(type)
	numbers := families if !is(type, Bit_Field) else {}
	kind := basic_kind_of(base)
	switch name {
	case "type_is_boolean":
		return .Boolean in families, true
	case "type_is_integer":
		return !is(type, Enum) && numbers & {.Integer, .Rune} != {}, true
	case "type_is_rune":
		return .Rune in families, true
	case "type_is_float":
		return .Float in families, true
	case "type_is_complex":
		return .Complex in families, true
	case "type_is_quaternion":
		return .Quaternion in families, true
	case "type_is_typeid":
		return kind == .Typeid, true
	case "type_is_any":
		return kind == .Any, true
	case "type_is_string":
		return kind == .String || kind == .Cstring || kind == .String16 || kind == .Cstring16, true
	case "type_is_string16":
		return kind == .String16, true
	case "type_is_cstring":
		return kind == .Cstring, true
	case "type_is_cstring16":
		return kind == .Cstring16, true
	case "type_is_endian_little":
		endianness, is_ordered := byte_order_of(type)
		return is_ordered && .Big_Endian not_in endianness, true
	case "type_is_endian_big":
		endianness, _ := byte_order_of(type)
		return .Big_Endian in endianness, true
	case "type_is_endian_platform":
		endianness, is_ordered := byte_order_of(type)
		return is_ordered && endianness == {}, true
	case "type_is_unsigned":
		return .Unsigned in numbers, true
	case "type_is_numeric":
		return numeric_element(type), true
	case "type_is_ordered":
		return families & ORDERED != {} || is(type, Pointer) || is(type, Multi_Pointer), true
	case "type_is_ordered_numeric":
		return numbers & {.Integer, .Rune, .Float} != {}, true
	case "type_is_indexable":
		return is_indexable(base), true
	case "type_is_sliceable":
		return is_sliceable(base), true
	case "type_is_comparable":
		return is_comparable(c, type), true
	case "type_is_valid_map_key":
		size, _ := size_of_type(c, type)
		return is_comparable(c, type) && size > 0, true
	case "type_is_simple_compare":
		return is_simple_compare(c, type, false), true
	case "type_is_nearly_simple_compare":
		return is_simple_compare(c, type, true), true
	case "type_is_dereferenceable":
		return is(type, Pointer) || is(type, Soa_Pointer), true
	case "type_is_valid_matrix_elements":
		return is(type, Basic) && families & {.Integer, .Rune, .Float, .Complex} != {}, true
	case "type_is_named":
		_, is_named := type.variant.(Named)
		return is_named || base == type && kind != .Invalid, true
	case "type_is_pointer":
		return is(type, Pointer) || kind == .Rawptr, true
	case "type_is_multi_pointer":
		return is(type, Multi_Pointer), true
	case "type_is_array":
		return is(type, Array) && !is_simd(type), true
	case "type_is_enumerated_array":
		return is(type, Enumerated_Array), true
	case "type_is_slice":
		return is(type, Slice), true
	case "type_is_dynamic_array":
		return is(type, Dynamic_Array), true
	case "type_is_fixed_capacity_dynamic_array":
		return is(type, Fixed_Dynamic_Array), true
	case "type_is_map":
		return is(type, Map), true
	case "type_is_struct":
		return is(type, Struct) || is(type, Soa), true
	case "type_is_union":
		return is(type, Union), true
	case "type_is_enum":
		return is(type, Enum), true
	case "type_is_proc":
		return is(type, Procedure), true
	case "type_is_bit_set":
		return is(type, Bit_Set), true
	case "type_is_bit_field":
		return is(type, Bit_Field), true
	case "type_is_simd_vector":
		return is_simd(type), true
	case "type_is_matrix":
		return is(type, Matrix), true
	case "type_has_nil":
		return has_nil(type), true
	case "type_is_internally_pointer_like":
		return is(type, Pointer) || is(type, Multi_Pointer) || is(type, Procedure) || kind == .Rawptr || kind == .Cstring || kind == .Cstring16, true
	case "type_is_specialization_of":
		named, is_named := type.variant.(Named)
		other, is_other_named := exact_variant(second.type, Named)
		if !is_named || !is_other_named {
			return false, true
		}
		return named.origin == other.origin, true
	case "type_is_variant_of":
		if found := variant_of(type, Union); found != nil {
			for variant in variants_of(c, found) {
				if are_identical(c, variant, second.type) {
					return true, true
				}
			}
		}
		return false, true
	case "type_has_field":
		field_name, _ := second.value.(string)
		return find_field(c, type, field_name) != nil, true
	case "type_is_specialized_polymorphic_record":
		named, is_named := type.variant.(Named)
		return is_named && len(named.arguments) > 0, true
	case "type_is_unspecialized_polymorphic_record":
		named, is_named := type.variant.(Named)
		return is_named && len(named.arguments) == 0 && named.symbol != nil && named.symbol.generic != nil, true
	case "type_is_subtype_of":
		return are_identical(c, type, second.type) || is_subtype(c, type, second.type), true
	case "type_is_superset_of", "type_enum_is_contiguous", "type_struct_has_implicit_padding", "type_is_matrix_row_major", "type_is_matrix_column_major", "type_has_shared_fields":
		return nil, true
	}
	return
}

@(private = "file")
numeric_element :: proc(type: ^Type) -> bool {
	base := base_type(type)
	if array := variant_of(base, Array); array != nil {
		return !array.is_simd && numeric_element(array.element)
	}
	return families_of(base) & NUMERIC != {} && !is(type, Bit_Field)
}

@(private = "file")
byte_order_of :: proc(type: ^Type) -> (order: Families, ok: bool) {
	core := core_type(type)
	if core == nil {
		return
	}
	#partial switch variant in core.variant {
	case Basic:
		return variant.families & {.Little_Endian, .Big_Endian}, true
	case Bit_Set:
		if variant.underlying == nil {
			return {}, true
		}
		return byte_order_of(variant.underlying)
	case Pointer, Multi_Pointer:
		return {}, true
	}
	return
}

@(private = "file")
is_indexable :: proc(base: ^Type) -> bool {
	#partial switch variant in base.variant {
	case Array:
		return !variant.is_simd
	case Enumerated_Array, Slice, Dynamic_Array, Fixed_Dynamic_Array, Map, Multi_Pointer, Matrix, Soa:
		return true
	case Basic:
		return variant.kind == .String || variant.kind == .String16
	}
	return false
}

@(private = "file")
is_sliceable :: proc(base: ^Type) -> bool {
	#partial switch variant in base.variant {
	case Array:
		return !variant.is_simd
	case Slice, Dynamic_Array, Fixed_Dynamic_Array, Soa:
		return true
	case Basic:
		return variant.kind == .String || variant.kind == .String16
	}
	return false
}

@(private = "file")
is_comparable :: proc(c: ^Program, type: ^Type, depth := 0) -> bool {
	base := base_type(type)
	if base == nil || depth > MAX_USING_DEPTH {
		return false
	}
	#partial switch &variant in base.variant {
	case Basic:
		return variant.kind != .Any && variant.kind != .Untyped_Nil
	case Slice, Dynamic_Array, Fixed_Dynamic_Array, Map, Soa:
		return false
	case Array:
		return is_comparable(c, variant.element, depth + 1)
	case Enumerated_Array:
		return is_comparable(c, variant.element, depth + 1)
	case Struct:
		for field in variant.fields {
			if !is_comparable(c, type_of_symbol(c, field), depth + 1) {
				return false
			}
		}
		return true
	case Union:
		for inner in variants_of(c, &variant) {
			if !is_comparable(c, inner, depth + 1) {
				return false
			}
		}
		return true
	}
	return true
}

@(private = "file")
is_simple_compare :: proc(c: ^Program, type: ^Type, allows_floats: bool, depth := 0) -> bool {
	base := base_type(type)
	if base == nil || depth > MAX_USING_DEPTH {
		return false
	}
	#partial switch &variant in base.variant {
	case Basic:
		if variant.families & {.Float, .Complex, .Quaternion} != {} {
			return allows_floats
		}
		return variant.families & {.Boolean, .Integer, .Rune, .Pointer} != {} || variant.kind == .Typeid
	case Pointer, Multi_Pointer, Soa_Pointer, Procedure, Bit_Set, Enum, Bit_Field:
		return true
	case Array:
		return is_simple_compare(c, variant.element, allows_floats, depth + 1)
	case Enumerated_Array:
		return is_simple_compare(c, variant.element, allows_floats, depth + 1)
	case Matrix:
		return is_simple_compare(c, variant.element, allows_floats, depth + 1)
	case Struct:
		for field in variant.fields {
			if !is_simple_compare(c, type_of_symbol(c, field), allows_floats, depth + 1) {
				return false
			}
		}
		return true
	case Union:
		variants := variants_of(c, &variant)
		return len(variants) == 1 && is_simple_compare(c, variants[0], allows_floats, depth + 1)
	}
	return false
}

@(private = "file")
merged_union :: proc(c: ^Program, first, second: ^Type) -> ^Type {
	a, b := variant_of(first, Union), variant_of(second, Union)
	if a == nil || b == nil {
		return first
	}
	merged := a^
	variants := make([dynamic]^Type, c.owner.allocator)
	append(&variants, ..variants_of(c, a))
	append(&variants, ..variants_of(c, b))
	merged.variants = variants[:]
	merged.has_lookup = true
	return create_type(c, merged)
}

@(private = "file", rodata)
FEATURES_OF_AMD64 := []string{"x87", "mmx", "fxsr", "cx8", "cx16", "cmov", "sahf", "sse", "sse2", "sse3", "ssse3", "sse4.1", "sse4.2", "popcnt", "crc32"}

@(private = "file", rodata)
FEATURES_OF_I386 := []string{"x87", "mmx", "fxsr", "cx8", "cmov", "sse", "sse2"}

@(private = "file", rodata)
FEATURES_OF_ARM64 := []string{"neon", "fp-armv8"}

@(private = "file", rodata)
FEATURES_OF_ARM32 := []string{"vfp2"}

@(private = "file", rodata)
FEATURES_OF_WASM := []string{"bulk-memory", "sign-ext", "mutable-globals", "nontrapping-fptoint", "multivalue", "reference-types"}

@(private = "file", rodata)
FEATURES_OF_RISCV64 := []string{"a", "f", "d", "m", "c"}

@(private = "file")
has_features :: proc(c: ^Program, features: string) -> bool {
	provided: []string
	switch c.settings.target.arch {
	case .Unknown:
	case .amd64:
		provided = FEATURES_OF_AMD64
	case .i386:
		provided = FEATURES_OF_I386
	case .arm64:
		provided = FEATURES_OF_ARM64
	case .arm32:
		provided = FEATURES_OF_ARM32
	case .wasm32, .wasm64p32:
		provided = FEATURES_OF_WASM
	case .riscv64:
		provided = FEATURES_OF_RISCV64
	}
	rest := features
	for feature in strings.split_iterator(&rest, ",") {
		if !slice.contains(provided, feature) {
			return false
		}
	}
	return true
}
