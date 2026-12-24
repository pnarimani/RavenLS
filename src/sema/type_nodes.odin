package sema

import "core:odin/ast"
import "core:strings"

@(private)
resolve_type :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr, initial: ^ast.Expr = nil) -> ^Type {
	if expression == nil {
		return nil
	}
	previous := c.owner
	c.owner = scope.owner
	defer c.owner = previous
	if array, is_array := unwrapped(expression).derived.(^ast.Array_Type); is_array && is_inferred_count(array.len) {
		return create_type(c, Array{element = resolve_type(c, scope, array.elem), count = count_elements(c, scope, initial)})
	}
	operand := check_expression(c, scope, expression)
	if operand.mode == .Type {
		return operand.type
	}
	if type, is_typeid := operand.value.(^Type); is_typeid {
		return type
	}
	return nil
}

@(private)
is_inferred_count :: proc(count: ^ast.Expr) -> bool {
	if count == nil {
		return false
	}
	unary, is_unary := count.derived.(^ast.Unary_Expr)
	return is_unary && unary.op.kind == .Question
}

@(private = "file")
count_elements :: proc(c: ^Program, scope: ^Scope, initial: ^ast.Expr) -> i64 {
	if initial == nil {
		return 0
	}
	literal, is_literal := ast.unparen_expr(initial).derived.(^ast.Comp_Lit)
	if !is_literal {
		return 0
	}
	count, next: i64
	for element in literal.elems {
		if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
			lower, upper, is_range := constant_range(c, scope, pair.field, nil)
			if !is_range {
				lower = constant_integer(check_value(c, scope, pair.field))
				upper = lower
			}
			next = upper
		}
		next += 1
		count = max(count, next)
	}
	return count
}

@(private)
constant_integer :: proc(operand: Operand) -> i64 {
	number, _ := operand.value.(i128)
	return i64(number)
}

@(private)
constant_range :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr, hint: ^Type) -> (lower, upper: i64, is_range: bool) {
	if expression == nil {
		return
	}
	range := ast.unparen_expr(expression).derived.(^ast.Binary_Expr) or_return
	#partial switch range.op.kind {
	case .Ellipsis, .Range_Full, .Range_Half:
		lower = constant_integer(check_value(c, scope, range.left, hint))
		upper = constant_integer(check_value(c, scope, range.right, hint))
		if range.op.kind == .Range_Half {
			upper -= 1
		}
		return lower, upper, true
	}
	return
}

@(private)
check_type_node :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr) -> (type: ^Type, is_type: bool) {
	#partial switch node in expression.derived {
	case ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Bit_Field_Type, ^ast.Proc_Type:
		if !scope.is_instance {
			if known, is_known := scope.file.package_.memo[expression]; is_known {
				return known.type, true
			}
		}
	}
	#partial switch node in expression.derived {
	case ^ast.Struct_Type:
		return resolve_struct(c, scope, node), true
	case ^ast.Union_Type:
		return resolve_union(c, scope, node), true
	case ^ast.Enum_Type:
		return resolve_enum(c, scope, node), true
	case ^ast.Bit_Field_Type:
		return resolve_bit_field(c, scope, node), true
	case ^ast.Proc_Type:
		return resolve_procedure_type(c, scope, node, nil), true
	case ^ast.Typeid_Type:
		if node.specialization != nil {
			resolve_type(c, scope, node.specialization)
		}
		return basic(.Typeid), true
	case ^ast.Helper_Type:
		return resolve_type(c, scope, node.type), true
	case ^ast.Distinct_Type:
		return resolve_type(c, scope, node.type), true
	case ^ast.Poly_Type:
		return resolve_generic(c, scope, node), true
	case ^ast.Pointer_Type:
		element := resolve_type(c, scope, node.elem)
		return create_type(c, Soa_Pointer{element}) if tag_name(node.tag) == "soa" else pointer_to(c, element), true
	case ^ast.Multi_Pointer_Type:
		return create_type(c, Multi_Pointer{resolve_type(c, scope, node.elem)}), true
	case ^ast.Array_Type:
		return resolve_array(c, scope, node), true
	case ^ast.Dynamic_Array_Type:
		element := resolve_type(c, scope, node.elem)
		if tag_name(node.tag) == "soa" {
			return create_type(c, Soa{kind = .Dynamic, element = element}), true
		}
		return create_type(c, Dynamic_Array{element}), true
	case ^ast.Fixed_Capacity_Dynamic_Array_Type:
		element := resolve_type(c, scope, node.elem)
		capacity, generic := resolve_count(c, scope, node.capacity)
		if tag_name(node.tag) == "soa" {
			return create_type(c, Soa{kind = .Fixed_Dynamic, element = element, count = capacity, generic_count = generic}), true
		}
		return create_type(c, Fixed_Dynamic_Array{element, capacity, generic}), true
	case ^ast.Map_Type:
		return create_type(c, Map{resolve_type(c, scope, node.key), resolve_type(c, scope, node.value)}), true
	case ^ast.Bit_Set_Type:
		return resolve_bit_set(c, scope, node), true
	case ^ast.Matrix_Type:
		rows, generic_rows := resolve_count(c, scope, node.row_count)
		columns, generic_columns := resolve_count(c, scope, node.column_count)
		element := resolve_type(c, scope, node.elem)
		return create_type(c, Matrix{element, rows, columns, generic_rows, generic_columns, false}), true
	case ^ast.Tag_Expr:
		if node.name != "row_major" && node.name != "column_major" && node.name != "type" {
			return nil, false
		}
		tagged := resolve_type(c, scope, node.expr)
		if grid, is_matrix := exact_variant(tagged, Matrix); is_matrix && node.name == "row_major" {
			grid.is_row_major = true
			return create_type(c, grid), true
		}
		return tagged, tagged != nil
	case ^ast.Relative_Type:
		return resolve_type(c, scope, node.type), true
	}
	return nil, false
}

@(private)
tag_name :: proc(tag: ^ast.Expr) -> string {
	if tag == nil {
		return ""
	}
	directive, is_directive := tag.derived.(^ast.Basic_Directive)
	return directive.name if is_directive else ""
}

@(private = "file")
resolve_generic :: proc(c: ^Program, scope: ^Scope, node: ^ast.Poly_Type) -> ^Type {
	if node.type == nil {
		return nil
	}
	symbol := find_name(c, scope, node.type.name, -1)
	if symbol == nil {
		return nil
	}
	record(c, scope, node.type, {mode = .Type, type = symbol.type, symbol = symbol}, nil)
	if symbol.kind == .Constant {
		return create_type(c, Generic{name = symbol.name, symbol = symbol})
	}
	if generic, is_unbound := exact_variant(symbol.type, Generic); is_unbound && generic.specialization == nil && node.specialization != nil {
		(&symbol.type.variant.(Generic)).specialization = resolve_type(c, scope, node.specialization)
	} else if node.specialization != nil {
		resolve_type(c, scope, node.specialization)
	}
	return symbol.type
}

@(private)
resolve_count :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr) -> (count: i64, generic: ^Type) {
	if expression == nil {
		return
	}
	if poly, is_poly := expression.derived.(^ast.Poly_Type); is_poly && poly.type != nil {
		symbol := find_name(c, scope, poly.type.name, -1)
		if symbol != nil {
			record(c, scope, poly.type, {mode = .Constant, type = symbol.type, value = symbol.value, symbol = symbol}, nil)
			return count_of_symbol(c, symbol)
		}
		return
	}
	operand := check_value(c, scope, expression)
	if operand.symbol != nil && .Polymorphic in operand.symbol.flags {
		return count_of_symbol(c, operand.symbol)
	}
	if operand.value == nil {
		return 0, create_type(c, Generic{name = "?"})
	}
	return constant_integer(operand), nil
}

@(private = "file")
count_of_symbol :: proc(c: ^Program, symbol: ^Symbol) -> (count: i64, generic: ^Type) {
	resolve_symbol(c, symbol)
	if number, is_known := symbol.value.(i128); is_known {
		return i64(number), nil
	}
	return 0, create_type(c, Generic{name = symbol.name, symbol = symbol})
}

@(private = "file")
resolve_array :: proc(c: ^Program, scope: ^Scope, node: ^ast.Array_Type) -> ^Type {
	tag := tag_name(node.tag)
	if node.len == nil {
		element := resolve_type(c, scope, node.elem)
		return create_type(c, Soa{kind = .Slice, element = element}) if tag == "soa" else slice_of(c, element)
	}
	if is_inferred_count(node.len) {
		return array_of(c, resolve_type(c, scope, node.elem), 0)
	}
	if _, is_poly := node.len.derived.(^ast.Poly_Type); !is_poly {
		index := check_expression(c, scope, node.len)
		if index.mode == .Type {
			return create_type(c, Enumerated_Array{resolve_type(c, scope, node.elem), index.type, tag == "sparse"})
		}
	}
	count, generic := resolve_count(c, scope, node.len)
	element := resolve_type(c, scope, node.elem)
	if tag == "soa" {
		return create_type(c, Soa{kind = .Fixed, element = element, count = count, generic_count = generic})
	}
	return create_type(c, Array{element, count, generic, tag == "simd"})
}

@(private = "file")
resolve_bit_set :: proc(c: ^Program, scope: ^Scope, node: ^ast.Bit_Set_Type) -> ^Type {
	set: Bit_Set
	if node.underlying != nil {
		set.underlying = resolve_type(c, scope, node.underlying)
	}
	if node.elem != nil {
		if range, is_range := ast.unparen_expr(node.elem).derived.(^ast.Binary_Expr); is_range {
			#partial switch range.op.kind {
			case .Ellipsis, .Range_Full, .Range_Half:
				left := check_value(c, scope, range.left)
				right := check_value(c, scope, range.right, left.type)
				set.is_range = true
				set.lower = constant_integer(left)
				set.upper = constant_integer(right) - (1 if range.op.kind == .Range_Half else 0)
				set.element = default_type(right.type if is_untyped(left.type) else left.type)
				return create_type(c, set)
			}
		}
		set.element = resolve_type(c, scope, node.elem)
	}
	return create_type(c, set)
}

@(private = "file")
resolve_struct :: proc(c: ^Program, scope: ^Scope, node: ^ast.Struct_Type) -> ^Type {
	type := create_type(c, Struct{node = node, scope = scope, is_raw_union = node.is_raw_union, is_packed = node.is_packed, is_generic = node.poly_params != nil && !scope.is_instance})
	record(c, scope, node, {mode = .Type, type = type}, nil)
	fields := make([dynamic]^Symbol, 0, node.name_count, c.owner.allocator)
	if node.fields != nil {
		inner := create_scope(c, .Record, scope, node)
		for field in node.fields.list {
			for name, i in field.names {
				ident := ident_of(name) or_continue
				symbol := create_field(c, inner, ident, field, i, .Field)
				append(&fields, symbol)
				declare_field(inner, symbol, end_of_field(field))
			}
		}
	}
	(&type.variant.(Struct)).fields = fields[:]
	return type
}

@(private = "file")
declare_field :: proc(scope: ^Scope, symbol: ^Symbol, visible_from: int) {
	symbol.visible_from = visible_from
	append(&scope.symbols, symbol)
	if .Using in symbol.flags {
		append(&scope.usings, Used_Members{symbol = symbol, visible_from = visible_from})
	}
}

@(private = "file")
end_of_field :: proc(field: ^ast.Field) -> int {
	switch {
	case field.default_value != nil:
		return field.default_value.end.offset
	case field.type != nil:
		return field.type.end.offset
	}
	return field.end.offset
}

@(private)
create_field :: proc(c: ^Program, scope: ^Scope, ident: ^ast.Ident, field: ^ast.Field, index: int, kind: Symbol_Kind) -> ^Symbol {
	symbol := new(Symbol, c.owner.allocator)
	symbol^ = {
		name     = ident.name,
		kind     = kind,
		ident    = ident,
		node     = field,
		index    = index,
		scope    = scope,
		file     = scope.file.file,
		package_ = scope.file.package_,
		flags    = field_flags(field),
	}
	return symbol
}

@(private = "file")
field_flags :: proc(field: ^ast.Field) -> (flags: Symbol_Flags) {
	if .Using in field.flags {
		flags += {.Using}
	}
	if .Subtype in field.flags {
		flags += {.Subtype}
	}
	if .Any_Int in field.flags {
		flags += {.Any_Int}
	}
	if .By_Ptr in field.flags {
		flags += {.By_Pointer}
	}
	if .C_Vararg in field.flags {
		flags += {.C_Variadic}
	}
	if .No_Broadcast in field.flags {
		flags += {.No_Broadcast}
	}
	if field.default_value != nil {
		flags += {.Has_Default}
	}
	if field.type != nil {
		if _, is_variadic := field.type.derived.(^ast.Ellipsis); is_variadic {
			flags += {.Variadic}
		}
	}
	return
}

@(private = "file")
resolve_union :: proc(c: ^Program, scope: ^Scope, node: ^ast.Union_Type) -> ^Type {
	type := create_type(c, Union{node = node, scope = scope, kind = node.kind, is_generic = node.poly_params != nil && !scope.is_instance})
	record(c, scope, node, {mode = .Type, type = type}, nil)
	return type
}

@(private)
variants_of :: proc(c: ^Program, found: ^Union) -> []^Type {
	if found.has_lookup {
		return found.variants
	}
	previous := c.owner
	c.owner = found.scope.owner
	variants := make([dynamic]^Type, 0, len(found.node.variants), c.owner.allocator)
	for variant in found.node.variants {
		append(&variants, resolve_type(c, found.scope, variant))
	}
	c.owner = previous
	if !c.is_aborted {
		found.variants = variants[:]
		found.has_lookup = true
	}
	return variants[:]
}

@(private = "file")
resolve_enum :: proc(c: ^Program, scope: ^Scope, node: ^ast.Enum_Type) -> ^Type {
	base := basic(.Int)
	if node.base_type != nil {
		base = resolve_type(c, scope, node.base_type)
	}
	type := create_type(c, Enum{node = node, base = base})
	record(c, scope, node, {mode = .Type, type = type}, nil)
	inner := create_scope(c, .Record, scope, node)
	values := make([dynamic]^Symbol, 0, len(node.fields), c.owner.allocator)
	previous: ^Symbol
	for field in node.fields {
		name := field
		if pair, is_pair := field.derived.(^ast.Field_Value); is_pair {
			name = pair.field
		}
		ident := ident_of(name) or_continue
		value := declare(inner, {name = ident.name, kind = .Constant, flags = {.Enum_Value}, ident = ident, node = field, type = type, previous = previous})
		value.index = len(values)
		value.visible_from = field.end.offset
		append(&values, value)
		previous = value
	}
	(&type.variant.(Enum)).values = values[:]
	if !scope.is_instance {
		scope.file.package_.scopes[node] = inner
	}
	return type
}

@(private)
resolve_enum_value :: proc(c: ^Program, symbol: ^Symbol) {
	start := symbol
	for start.previous != nil && (start == symbol || start.state != .Resolved) && explicit_enum_value(start) == nil {
		start = start.previous
	}
	number: i128
	is_known := true
	enumeration := variant_of(symbol.type, Enum)
	if enumeration == nil {
		return
	}
	for i in start.index ..= symbol.index {
		value := enumeration.values[i]
		if value.state != .Resolved {
			explicit := explicit_enum_value(value)
			if explicit != nil {
				operand := check_value(c, symbol.scope, explicit, symbol.type)
				number, is_known = operand.value.(i128)
			}
			if is_known {
				value.value = number
			}
			if value != symbol && !c.is_aborted {
				value.state = .Resolved
			}
		} else {
			number, is_known = value.value.(i128)
		}
		number += 1
	}
}

@(private = "file")
explicit_enum_value :: proc(symbol: ^Symbol) -> ^ast.Expr {
	pair, is_pair := symbol.node.derived.(^ast.Field_Value)
	return pair.value if is_pair else nil
}

@(private = "file")
resolve_bit_field :: proc(c: ^Program, scope: ^Scope, node: ^ast.Bit_Field_Type) -> ^Type {
	type := create_type(c, Bit_Field{node = node, backing = resolve_type(c, scope, node.backing_type)})
	record(c, scope, node, {mode = .Type, type = type}, nil)
	fields := make([dynamic]^Symbol, 0, len(node.fields), c.owner.allocator)
	inner := create_scope(c, .Record, scope, node)
	for field, i in node.fields {
		ident := ident_of(field.name) or_continue
		visible_from := field.bit_size.end.offset if field.bit_size != nil else field.end.offset
		append(&fields, declare(inner, {name = ident.name, kind = .Field, ident = ident, node = field, index = i, visible_from = visible_from}))
	}
	(&type.variant.(Bit_Field)).fields = fields[:]
	return type
}

record_parameters :: proc(expression: ^ast.Expr) -> ^ast.Field_List {
	if expression == nil {
		return nil
	}
	#partial switch node in unwrapped(expression).derived {
	case ^ast.Struct_Type:
		return node.poly_params
	case ^ast.Union_Type:
		return node.poly_params
	}
	return nil
}

@(private)
record_scope :: proc(c: ^Program, parent: ^Scope, node: ^ast.Expr, parameters: ^ast.Field_List) -> ^Scope {
	if known := parent.file.package_.scopes[node]; known != nil && !parent.is_instance {
		return known
	}
	scope := create_scope(c, .Record, parent, node)
	declare_record_parameters(c, scope, parameters)
	if !parent.is_instance {
		parent.file.package_.scopes[node] = scope
	}
	return scope
}

@(private = "file")
declare_record_parameters :: proc(c: ^Program, scope: ^Scope, parameters: ^ast.Field_List) {
	for field in parameters.list {
		for name, i in field.names {
			ident := ident_of(name) or_continue
			symbol := create_field(c, scope, ident, field, i, .Parameter)
			symbol.flags += {.Polymorphic}
			symbol.visible_from = end_of_field(field)
			append(&scope.symbols, symbol)
		}
	}
	for symbol in scope.symbols {
		resolve_symbol(c, symbol)
	}
}

@(private)
convention_of :: proc(c: ^Program, node: ^ast.Proc_Type, symbol: ^Symbol) -> string {
	name := "odin"
	switch convention in node.calling_convention {
	case string:
		name = strings.trim(convention, "\"`")
	case ast.Proc_Calling_Convention_Extra:
		name = "cdecl"
		if symbol != nil && symbol.foreign_block != nil {
			if value, _ := attribute_value(symbol.foreign_block.attributes[:], "default_calling_convention"); value != nil {
				operand := check_value(c, symbol.scope, value)
				name = operand.value.(string) or_else name
			}
		}
	}
	switch name {
	case "system":
		return "stdcall" if c.settings.target.os == .Windows else "cdecl"
	case "c":
		return "cdecl"
	case "std":
		return "stdcall"
	case "fast":
		return "fastcall"
	}
	return name
}

@(private)
resolve_procedure_type :: proc(c: ^Program, scope: ^Scope, node: ^ast.Proc_Type, symbol: ^Symbol, bindings: []Type_Argument = nil) -> ^Type {
	if node == nil {
		return nil
	}
	is_shared := !scope.is_instance && bindings == nil
	if is_shared {
		if known, is_known := scope.file.package_.memo[node]; is_known {
			return known.type
		}
	}
	type := create_type(c, Procedure{node = node, tags = node.tags, is_generic = node.generic && !scope.is_instance && bindings == nil, is_diverging = node.diverging})
	inner := create_instance_scope(c, .Signature, scope, node) if bindings != nil else create_scope(c, .Signature, scope, node)
	inner.procedure = type
	if symbol != nil {
		inner.name = symbol.name
	}
	if is_shared {
		scope.file.package_.scopes[node] = inner
		record(c, scope, node, {mode = .Type, type = type}, nil)
	}
	procedure := &type.variant.(Procedure)
	procedure.scope = inner
	procedure.convention = convention_of(c, node, symbol)
	for binding in bindings {
		bound := declare(inner, {name = binding.name, kind = .Type if binding.value == nil else .Constant, type = binding.type, value = binding.value, state = .Resolved})
		bound.flags += {.Static_Name}
	}
	if node.params != nil {
		procedure.parameters = declare_parameters(c, inner, node.params, bindings)
	}
	if node.results != nil {
		procedure.results = declare_parameters(c, inner, node.results, nil)
		for result in procedure.results {
			result.flags += {.Result}
		}
	}
	for declared in inner.symbols {
		procedure.is_generic ||= bindings == nil && .Polymorphic in declared.flags
	}
	for parameter in procedure.parameters {
		procedure.is_variadic ||= .Variadic in parameter.flags
		procedure.is_c_variadic ||= .C_Variadic in parameter.flags
	}
	if is_shared {
		forget_unfinished(c, scope, node)
	}
	return type
}

@(private = "file")
declare_parameters :: proc(c: ^Program, scope: ^Scope, list: ^ast.Field_List, bindings: []Type_Argument) -> []^Symbol {
	parameters := make([dynamic]^Symbol, 0, len(list.list), c.owner.allocator)
	for field in list.list {
		declare_generics(c, scope, field.type)
		if len(field.names) == 0 {
			symbol := new(Symbol, c.owner.allocator)
			symbol^ = {
				kind     = .Parameter,
				node     = field,
				scope    = scope,
				file     = scope.file.file,
				package_ = scope.file.package_,
				flags    = field_flags(field),
			}
			append(&parameters, symbol)
			continue
		}
		for name, i in field.names {
			ident := ident_of(name) or_continue
			symbol := create_field(c, scope, ident, field, i, .Parameter)
			symbol.visible_from = end_of_field(field)
			if _, is_generic_name := name.derived.(^ast.Poly_Type); is_generic_name {
				symbol.flags += {.Polymorphic}
				for binding in bindings {
					if binding.name == ident.name {
						hide_binding(scope, binding.name, symbol.visible_from)
						symbol.kind = .Type if binding.value == nil else .Constant
						symbol.type = binding.type
						symbol.value = binding.value
						symbol.state = .Resolved
					}
				}
			}
			append(&parameters, symbol)
			append(&scope.symbols, symbol)
			if .Using in symbol.flags {
				append(&scope.usings, Used_Members{symbol = symbol, visible_from = scope.node.end.offset})
			}
		}
	}
	return parameters[:]
}

@(private = "file")
hide_binding :: proc(scope: ^Scope, name: string, until: int) {
	for symbol in scope.symbols {
		if symbol.ident == nil && symbol.name == name {
			symbol.visible_from = until
		}
	}
}

@(private = "file")
declare_generics :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr, is_count := false) {
	if expression == nil {
		return
	}
	#partial switch node in expression.derived {
	case ^ast.Poly_Type:
		if node.type != nil && find_in_scope(c, scope, node.type.name, -1) == nil {
			symbol := declare(scope, {name = node.type.name, kind = .Constant if is_count else .Type, state = .Resolved, ident = node.type, node = node, flags = {.Polymorphic}, visible_from = node.end.offset})
			symbol.type = basic(.Untyped_Integer) if is_count else create_type(c, Generic{name = node.type.name, symbol = symbol})
		} else if node.type != nil {
			symbol := find_in_scope(c, scope, node.type.name, -1)
			if symbol.ident == nil {
				symbol.ident = node.type
				symbol.node = node
				symbol.flags += {.Polymorphic}
				symbol.visible_from = node.end.offset
			}
		}
		declare_generics(c, scope, node.specialization)
	case ^ast.Typeid_Type:
		declare_generics(c, scope, node.specialization)
	case ^ast.Paren_Expr:
		declare_generics(c, scope, node.expr)
	case ^ast.Ellipsis:
		declare_generics(c, scope, node.expr)
	case ^ast.Helper_Type:
		declare_generics(c, scope, node.type)
	case ^ast.Pointer_Type:
		declare_generics(c, scope, node.elem)
	case ^ast.Multi_Pointer_Type:
		declare_generics(c, scope, node.elem)
	case ^ast.Array_Type:
		declare_generics(c, scope, node.len, is_count = true)
		declare_generics(c, scope, node.elem)
	case ^ast.Dynamic_Array_Type:
		declare_generics(c, scope, node.elem)
	case ^ast.Fixed_Capacity_Dynamic_Array_Type:
		declare_generics(c, scope, node.capacity, is_count = true)
		declare_generics(c, scope, node.elem)
	case ^ast.Bit_Set_Type:
		declare_generics(c, scope, node.elem)
		declare_generics(c, scope, node.underlying)
	case ^ast.Map_Type:
		declare_generics(c, scope, node.key)
		declare_generics(c, scope, node.value)
	case ^ast.Matrix_Type:
		declare_generics(c, scope, node.row_count, is_count = true)
		declare_generics(c, scope, node.column_count, is_count = true)
		declare_generics(c, scope, node.elem)
	case ^ast.Call_Expr:
		callee := check_expression(c, scope, node.expr)
		for argument, i in node.args {
			value := argument
			if pair, is_pair := argument.derived.(^ast.Field_Value); is_pair {
				value = pair.value
			}
			declare_generics(c, scope, value, is_count = is_constant_parameter(c, callee, i))
		}
	case ^ast.Proc_Type:
		if node.params != nil {
			for field in node.params.list {
				declare_generics(c, scope, field.type)
			}
		}
		if node.results != nil {
			for field in node.results.list {
				declare_generics(c, scope, field.type)
			}
		}
	}
}

@(private = "file")
is_constant_parameter :: proc(c: ^Program, callee: Operand, index: int) -> bool {
	parameters := generic_parameters(c, callee.symbol)
	if index >= len(parameters) {
		return false
	}
	resolve_symbol(c, parameters[index])
	return parameters[index].kind == .Constant
}

@(private)
generic_parameters :: proc(c: ^Program, symbol: ^Symbol) -> []^Symbol {
	if symbol == nil {
		return nil
	}
	resolve_symbol(c, symbol)
	generic := symbol.generic
	if generic == nil {
		return nil
	}
	declaration, is_declaration := generic.node.derived.(^ast.Value_Decl)
	if !is_declaration || generic.index >= len(declaration.values) {
		return nil
	}
	parameters := record_parameters(declaration.values[generic.index])
	if parameters == nil {
		return nil
	}
	previous := c.owner
	c.owner = generic.scope.owner
	defer c.owner = previous
	return record_scope(c, generic.scope, declaration.values[generic.index], parameters).symbols[:]
}
