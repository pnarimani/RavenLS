package sema

import "core:odin/ast"
import "core:strings"

@(private)
Bindings :: [dynamic]Type_Argument

@(private)
find_binding :: proc(bindings: []Type_Argument, name: string) -> ^Type_Argument {
	for &binding in bindings {
		if binding.name == name {
			return &binding
		}
	}
	return nil
}

@(private = "file")
bind :: proc(bindings: ^Bindings, name: string, type: ^Type, value: Value = nil) {
	if find_binding(bindings[:], name) == nil {
		append(bindings, Type_Argument{name, type, value})
	}
}

@(private)
infer_bindings :: proc(c: ^Program, scope: ^Scope, procedure: ^Procedure, arguments: []Argument, positions: []int) -> (bindings: []Type_Argument, is_inferred: bool) {
	found := make(Bindings, 0, 8, context.temp_allocator)
	is_inferred = true
	for argument, i in arguments {
		if positions[i] < 0 {
			continue
		}
		parameter := procedure.parameters[positions[i]]
		type := type_of_symbol(c, parameter)
		if parameter.kind == .Type {
			is_inferred &&= bind_type_parameter(c, parameter, argument.operand, &found)
			continue
		}
		if parameter.kind == .Constant && .Polymorphic in parameter.flags {
			value := argument.operand.value
			if value == nil && argument.operand.symbol != nil && .Polymorphic in argument.operand.symbol.flags {
				bind(&found, parameter.name, create_type(c, Generic{name = argument.operand.symbol.name, symbol = argument.operand.symbol}))
				continue
			}
			if value == nil {
				value = (^Compound)(nil)
			}
			bind(&found, parameter.name, default_type(argument.operand.type) if is_generic(type) || type == nil else type, value)
			continue
		}
		if !is_generic(type) {
			continue
		}
		if .Variadic in parameter.flags && !argument.is_spread && argument.name == nil {
			type = element_of(type)
		}
		if !is_known(argument.operand.type) {
			continue
		}
		is_inferred &&= unify(c, type, default_type(argument.operand.type), &found)
	}
	return found[:], is_inferred
}

@(private = "file")
bind_type_parameter :: proc(c: ^Program, parameter: ^Symbol, operand: Operand, bindings: ^Bindings) -> bool {
	if operand.mode != .Type {
		return false
	}
	generic, is_unbound := type_of_symbol(c, parameter).variant.(Generic)
	if is_unbound && generic.specialization != nil && !specialize(c, generic.specialization, operand.type, bindings, 0) {
		return false
	}
	bind(bindings, parameter.name, operand.type)
	return true
}

@(private = "file")
specialize :: proc(c: ^Program, specialization, argument: ^Type, bindings: ^Bindings, depth: int) -> bool {
	if is_generic(specialization) {
		return unify(c, specialization, argument, bindings, depth)
	}
	wanted, is_named := exact_variant(specialization, Named)
	given, is_given_named := exact_variant(argument, Named)
	if is_named && is_given_named && wanted.symbol != nil && wanted.symbol.generic != nil && len(wanted.arguments) == 0 {
		return given.origin == wanted.origin
	}
	return are_identical(c, specialization, argument) || are_identical(c, base_type(specialization), base_type(argument))
}

@(private)
unify :: proc(c: ^Program, parameter, argument: ^Type, bindings: ^Bindings, depth := 0) -> bool {
	if parameter == nil || argument == nil || depth > 32 {
		return true
	}
	next := depth + 1
	if generic, is_unbound := parameter.variant.(Generic); is_unbound {
		if find_binding(bindings[:], generic.name) != nil {
			return true
		}
		if generic.specialization != nil && !specialize(c, generic.specialization, argument, bindings, next) {
			return false
		}
		bind(bindings, generic.name, argument)
		return true
	}
	if !is_generic(parameter) {
		return true
	}
	if named, is_named := parameter.variant.(Named); is_named {
		return unify_named(c, named, argument, bindings, next)
	}
	source := base_type(argument)
	if source == nil {
		return true
	}
	#partial switch wanted in parameter.variant {
	case Pointer:
		if given, same := source.variant.(Pointer); same {
			return unify(c, wanted.element, given.element, bindings, next)
		}
		if given, same := source.variant.(Multi_Pointer); same {
			return unify(c, wanted.element, given.element, bindings, next)
		}
		return false
	case Multi_Pointer:
		if given, same := source.variant.(Multi_Pointer); same {
			return unify(c, wanted.element, given.element, bindings, next)
		}
		if given, same := source.variant.(Pointer); same {
			return unify(c, wanted.element, given.element, bindings, next)
		}
		return false
	case Soa_Pointer:
		given := source.variant.(Soa_Pointer) or_return
		return unify(c, wanted.element, given.element, bindings, next)
	case Slice:
		given := source.variant.(Slice) or_return
		return unify(c, wanted.element, given.element, bindings, next)
	case Dynamic_Array:
		given := source.variant.(Dynamic_Array) or_return
		return unify(c, wanted.element, given.element, bindings, next)
	case Fixed_Dynamic_Array:
		given := source.variant.(Fixed_Dynamic_Array) or_return
		return unify_count(c, wanted.generic_capacity, wanted.capacity, given.capacity, given.generic_capacity, bindings) && unify(c, wanted.element, given.element, bindings, next)
	case Array:
		if given, same := source.variant.(Enumerated_Array); same && wanted.generic_count != nil && !wanted.is_simd {
			bind(bindings, wanted.generic_count.variant.(Generic).name, given.index)
			return unify(c, wanted.element, given.element, bindings, next)
		}
		given := source.variant.(Array) or_return
		if wanted.is_simd != given.is_simd {
			return false
		}
		return unify_count(c, wanted.generic_count, wanted.count, given.count, given.generic_count, bindings) && unify(c, wanted.element, given.element, bindings, next)
	case Enumerated_Array:
		given := source.variant.(Enumerated_Array) or_return
		return unify(c, wanted.index, given.index, bindings, next) && unify(c, wanted.element, given.element, bindings, next)
	case Soa:
		given := source.variant.(Soa) or_return
		if given.kind != wanted.kind {
			return false
		}
		return unify_count(c, wanted.generic_count, wanted.count, given.count, given.generic_count, bindings) && unify(c, wanted.element, given.element, bindings, next)
	case Map:
		given := source.variant.(Map) or_return
		return unify(c, wanted.key, given.key, bindings, next) && unify(c, wanted.value, given.value, bindings, next)
	case Matrix:
		given := source.variant.(Matrix) or_return
		return(
			unify_count(c, wanted.generic_rows, wanted.rows, given.rows, given.generic_rows, bindings) &&
			unify_count(c, wanted.generic_columns, wanted.columns, given.columns, given.generic_columns, bindings) &&
			unify(c, wanted.element, given.element, bindings, next) \
		)
	case Bit_Set:
		given := source.variant.(Bit_Set) or_return
		return unify(c, wanted.element, given.element, bindings, next)
	case Procedure:
		given := source.variant.(Procedure) or_return
		if len(given.parameters) != len(wanted.parameters) || len(given.results) != len(wanted.results) {
			return false
		}
		for symbol, i in wanted.parameters {
			unify(c, type_of_symbol(c, symbol), type_of_symbol(c, given.parameters[i]), bindings, next) or_return
		}
		for symbol, i in wanted.results {
			unify(c, type_of_symbol(c, symbol), type_of_symbol(c, given.results[i]), bindings, next) or_return
		}
		return true
	}
	return false
}

@(private = "file")
unify_count :: proc(c: ^Program, generic: ^Type, wanted, given: i64, given_generic: ^Type, bindings: ^Bindings) -> bool {
	if generic == nil {
		return wanted == given
	}
	unbound := generic.variant.(Generic) or_return
	if given_generic != nil {
		bind(bindings, unbound.name, given_generic)
	} else {
		bind(bindings, unbound.name, basic(.Untyped_Integer), i128(given))
	}
	return true
}

@(private = "file")
unify_named :: proc(c: ^Program, wanted: Named, argument: ^Type, bindings: ^Bindings, depth: int) -> bool {
	given := argument.variant.(Named) or_return
	if given.origin != wanted.origin || len(given.arguments) != len(wanted.arguments) {
		return false
	}
	for expected, i in wanted.arguments {
		actual := given.arguments[i]
		if expected.value != nil {
			if actual.value != nil && !values_equal(c, expected.value, actual.value) {
				return false
			}
			continue
		}
		if generic, is_unbound := exact_variant(expected.type, Generic); is_unbound && actual.value != nil {
			bind(bindings, generic.name, actual.type, actual.value)
			continue
		}
		unify(c, expected.type, actual.type, bindings, depth) or_return
	}
	return true
}

@(private)
instantiate_procedure :: proc(c: ^Program, symbol: ^Symbol, type: ^Type, bindings: []Type_Argument) -> ^Type {
	procedure := variant_of(type, Procedure)
	if known := find_instance(c, symbol, bindings); known != nil {
		return known
	}
	instance := resolve_procedure_type(c, procedure.scope.parent, procedure.node, symbol, clone_arguments(c, bindings))
	instantiated := &instance.variant.(Procedure)
	instantiated.tags = procedure.tags
	instantiated.convention = procedure.convention
	remember_instance(c, symbol, bindings, instance)
	return instance
}

@(private = "file")
clone_arguments :: proc(c: ^Program, arguments: []Type_Argument) -> []Type_Argument {
	copied := make([]Type_Argument, len(arguments), c.owner.allocator)
	copy(copied, arguments)
	return copied
}

@(private = "file")
find_instance :: proc(c: ^Program, symbol: ^Symbol, arguments: []Type_Argument) -> ^Type {
	if symbol == nil {
		return nil
	}
	search: for instance in c.owner.instances[symbol] {
		if len(instance.arguments) != len(arguments) {
			continue
		}
		for argument, i in arguments {
			known := instance.arguments[i]
			if known.name != argument.name || !values_equal(c, known.value, argument.value) || !are_identical(c, known.type, argument.type) || !have_same_aliases(known.type, argument.type) {
				continue search
			}
			if of_value, is_type := argument.value.(^Type); is_type && !have_same_aliases(known.value.(^Type), of_value) {
				continue search
			}
		}
		return instance.type
	}
	return nil
}

@(private = "file")
remember_instance :: proc(c: ^Program, symbol: ^Symbol, arguments: []Type_Argument, type: ^Type) {
	if symbol == nil || c.is_aborted {
		return
	}
	if symbol not_in c.owner.instances {
		c.owner.instances[symbol] = make([dynamic]^Instance, 0, 4, c.owner.allocator)
	}
	instance := new_clone(Instance{clone_arguments(c, arguments), type}, c.owner.allocator)
	append(&c.owner.instances[symbol], instance)
}

@(private = "file")
forget_instance :: proc(c: ^Program, symbol: ^Symbol, type: ^Type) {
	instances := c.owner.instances[symbol] or_else nil
	#reverse for instance, i in instances {
		if instance.type == type {
			unordered_remove(&c.owner.instances[symbol], i)
			return
		}
	}
}

@(private)
are_clauses_met :: proc(c: ^Program, symbol: ^Symbol, scope: ^Scope, must_be_known := false) -> bool {
	if symbol == nil {
		return true
	}
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	if !is_declaration || symbol.index >= len(declaration.values) {
		return true
	}
	literal, is_literal := ast.unparen_expr(declaration.values[symbol.index]).derived.(^ast.Proc_Lit)
	if !is_literal {
		return true
	}
	for clause in literal.where_clauses {
		operand := check_value(c, scope, clause)
		is_met, is_constant := operand.value.(bool)
		if is_constant && !is_met || !is_constant && (must_be_known || asks_more_than_the_type_has(c, scope, clause)) {
			return false
		}
	}
	return true
}

@(private = "file")
asks_more_than_the_type_has :: proc(c: ^Program, scope: ^Scope, clause: ^ast.Expr) -> bool {
	#partial switch node in ast.unparen_expr(clause).derived {
	case ^ast.Binary_Expr:
		return asks_more_than_the_type_has(c, scope, node.left) || asks_more_than_the_type_has(c, scope, node.right)
	case ^ast.Call_Expr:
		selector, is_selector := node.expr.derived.(^ast.Selector_Expr)
		if !is_selector || selector.field == nil || len(node.args) != 1 || !strings.has_prefix(selector.field.name, "type_bit_set_") {
			return false
		}
		operand := check_value(c, scope, node.args[0])
		return operand.mode == .Type && operand.type != nil && !is(operand.type, Generic) && !is(operand.type, Bit_Set)
	}
	return false
}

@(private)
check_generic_call :: proc(c: ^Program, scope: ^Scope, callee: Operand, arguments: []^ast.Expr) -> Operand {
	generic := callee.symbol.generic if callee.symbol != nil else nil
	parameters := generic_parameters(c, callee.symbol)
	if generic == nil || len(parameters) == 0 {
		return callee
	}
	bound := make([]Type_Argument, len(parameters), context.temp_allocator)
	for parameter, i in parameters {
		bound[i].name = parameter.name
	}
	for argument, i in arguments {
		position := i
		value := argument
		if pair, is_pair := argument.derived.(^ast.Field_Value); is_pair {
			value = pair.value
			position = -1
			if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
				for parameter, at in parameters {
					if parameter.name == ident.name {
						position = at
						record(c, scope, ident, operand_of_symbol(c, parameter), nil)
					}
				}
			}
		}
		if position < 0 || position >= len(parameters) {
			continue
		}
		bound[position] = resolve_generic_argument(c, scope, parameters[position], value)
	}
	for parameter, i in parameters {
		if bound[i].type == nil && bound[i].value == nil {
			if field, is_field := parameter.node.derived.(^ast.Field); is_field && field.default_value != nil {
				bound[i] = resolve_generic_argument(c, parameter.scope, parameter, field.default_value)
			}
		}
	}
	return {mode = .Type, type = instantiate_record(c, generic, bound), symbol = generic}
}

@(private = "file")
resolve_generic_argument :: proc(c: ^Program, scope: ^Scope, parameter: ^Symbol, expression: ^ast.Expr) -> Type_Argument {
	if poly, is_poly := expression.derived.(^ast.Poly_Type); is_poly && poly.type != nil {
		type := resolve_type(c, scope, expression)
		if symbol := find_name(c, scope, poly.type.name, -1); symbol != nil && symbol.value != nil {
			return {parameter.name, symbol.type, symbol.value}
		}
		return {parameter.name, type, nil}
	}
	if parameter.kind == .Type {
		return {parameter.name, resolve_type(c, scope, expression), nil}
	}
	operand := check_value(c, scope, expression, parameter.type)
	if operand.value == nil {
		if operand.symbol != nil && .Polymorphic in operand.symbol.flags {
			generic := operand.symbol.type
			if generic == nil || !is(generic, Generic) {
				generic = create_type(c, Generic{name = operand.symbol.name, symbol = operand.symbol})
			}
			return {parameter.name, generic, nil}
		}
		return {parameter.name, operand.type, new_clone(Compound{expression, scope}, c.owner.allocator)}
	}
	return {parameter.name, parameter.type, convert_constant(c, operand.value, parameter.type)}
}

@(private = "file")
instantiate_record :: proc(c: ^Program, generic: ^Symbol, arguments: []Type_Argument) -> ^Type {
	if known := find_instance(c, generic, arguments); known != nil {
		return known
	}
	bound := clone_arguments(c, arguments)
	type := create_type(c, Named{symbol = generic, origin = generic, arguments = bound})
	remember_instance(c, generic, arguments, type)
	declaration := generic.node.derived.(^ast.Value_Decl)
	expression := declaration.values[generic.index]
	scope := create_instance_scope(c, .Record, generic.scope, expression)
	parameters := generic_parameters(c, generic)
	for argument, i in bound {
		symbol := declare(scope, {name = argument.name, kind = parameters[i].kind, state = .Resolved, type = argument.type, value = argument.value, ident = parameters[i].ident, node = parameters[i].node})
		if argument.value == nil && argument.type != nil && is(argument.type, Generic) {
			symbol.flags += {.Polymorphic}
		}
	}
	base := base_type(resolve_type(c, scope, expression))
	(&type.variant.(Named)).base = base
	if c.is_aborted {
		forget_instance(c, generic, type)
	}
	return type
}
