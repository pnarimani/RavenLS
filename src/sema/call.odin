package sema

import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
MAX_DISTANCE :: 10

@(private)
UNKNOWN_DISTANCE :: MAX_DISTANCE

@(private)
Argument :: struct {
	name:       ^ast.Ident,
	expression: ^ast.Expr,
	operand:    Operand,
	is_spread:  bool,
}

Suitability :: enum u8 {
	Mismatch,
	Incomplete,
	Applicable,
}

Candidate :: struct {
	symbol:      ^Symbol,
	type:        ^Type,
	suitability: Suitability,
	fit:         int,
	position:    int,
}

Outcome :: enum u8 {
	None,
	Selected,
	Ambiguous,
}

Call_Resolution :: struct {
	group:      ^Symbol,
	candidates: []Candidate,
	outcome:    Outcome,
}

@(private)
Instance :: struct {
	arguments: []Type_Argument,
	type:      ^Type,
}

@(private)
check_call :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, hint: ^Type) -> Operand {
	if directive, is_directive := node.expr.derived.(^ast.Basic_Directive); is_directive {
		return check_directive_call(c, scope, node, directive, hint)
	}
	callee := check_expression(c, scope, node.expr)
	operand := check_call_of(c, scope, node, callee, nil, hint)
	if is_new_instance(c, operand) {
		if selector, is_selector := node.expr.derived.(^ast.Selector_Expr); is_selector {
			operand.type = pointer_to(c, check_value(c, scope, selector.expr).type)
		}
	}
	return operand
}

@(private = "file")
is_new_instance :: proc(c: ^Program, operand: Operand) -> bool {
	named, is_named := exact_variant(operand.type, Named)
	return is_named && named.origin != nil && named.origin.name == "objc_instancetype" && is_intrinsics(c, named.origin.package_)
}

@(private)
check_selector_call :: proc(c: ^Program, scope: ^Scope, node: ^ast.Selector_Call_Expr, hint: ^Type) -> Operand {
	selector, is_selector := ast.unparen_expr(node.expr).derived.(^ast.Selector_Expr)
	if !is_selector || node.call == nil {
		return INVALID
	}
	callee := check_selector(c, scope, selector)
	record(c, scope, node.call.expr, callee, nil)
	receiver := Argument {
		expression = selector.expr,
		operand    = check_value(c, scope, selector.expr),
	}
	if receiver.operand.mode == .Type {
		return check_call_of(c, scope, node.call, callee, nil, hint)
	}
	operand := check_call_of(c, scope, node.call, callee, &receiver, hint)
	if is_new_instance(c, operand) {
		operand.type = receiver.operand.type
	}
	record(c, scope, node.call, operand, hint)
	return operand
}

@(private = "file")
check_call_of :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, callee: Operand, receiver: ^Argument, hint: ^Type) -> Operand {
	#partial switch callee.mode {
	case .Type:
		if len(generic_parameters(c, callee.symbol)) > 0 && is_unspecialized(callee) {
			return check_generic_call(c, scope, callee, node.args)
		}
		return check_conversion(c, scope, node, callee.type)
	case .Builtin:
		return check_builtin_call(c, scope, node, callee.symbol, hint)
	case .Group:
		return check_group_call(c, scope, node, callee.symbol, receiver)
	}

	arguments := collect_arguments(c, scope, node, receiver)
	procedure := variant_of(dereferenced(callee.type), Procedure)
	if procedure == nil {
		return INVALID
	}
	candidate := match_procedure(c, scope, callee.symbol, dereferenced(callee.type), arguments)
	remember_call(c, scope, node, {candidates = single_candidate(c, candidate), outcome = .Selected})
	settle_arguments(c, scope, candidate.type, arguments)
	return result_of_call(c, candidate.type)
}

@(private = "file")
single_candidate :: proc(c: ^Program, candidate: Candidate) -> []Candidate {
	candidates := make([]Candidate, 1, c.owner.allocator)
	candidates[0] = candidate
	return candidates
}

@(private = "file")
remember_call :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, resolution: Call_Resolution) {
	if scope.is_instance || c.is_aborted {
		return
	}
	scope.file.package_.calls[node] = new_clone(resolution, c.owner.allocator)
}

@(private)
is_unspecialized :: proc(operand: Operand) -> bool {
	named, is_named := exact_variant(operand.type, Named)
	return is_named && len(named.arguments) == 0
}

@(private = "file")
check_conversion :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, target: ^Type) -> Operand {
	operand: Operand
	for argument in node.args {
		operand = check_value(c, scope, argument, target)
	}
	if operand.mode == .Constant && !is(target, Union) {
		return {mode = .Constant, type = target, value = convert_constant(c, operand.value, target)}
	}
	return {mode = .Value, type = target}
}

@(private)
result_of_call :: proc(c: ^Program, type: ^Type) -> Operand {
	procedure := variant_of(type, Procedure)
	if procedure == nil {
		return INVALID
	}
	types := result_types_of(c, procedure)
	switch len(types) {
	case 0:
		return {mode = .No_Value}
	case 1:
		return {mode = .Value, type = types[0]}
	}
	is_optional := procedure.tags & {.Optional_Ok, .Optional_Allocator_Error} != {}
	return {mode = .Optional_Ok if is_optional else .Value, type = create_type(c, Tuple{types})}
}

@(private)
result_types_of :: proc(c: ^Program, procedure: ^Procedure) -> []^Type {
	if procedure.has_result_types {
		return procedure.result_types
	}
	types := make([]^Type, len(procedure.results), procedure.scope.owner.allocator if procedure.scope != nil else c.owner.allocator)
	for result, i in procedure.results {
		types[i] = type_of_symbol(c, result)
	}
	if !c.is_aborted {
		procedure.result_types = types
		procedure.has_result_types = true
	}
	return types
}

@(private)
collect_arguments :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, receiver: ^Argument) -> []Argument {
	arguments := make([dynamic]Argument, 0, len(node.args) + 1, context.temp_allocator)
	if receiver != nil {
		append(&arguments, receiver^)
	}
	has_spread := node.ellipsis.kind == .Ellipsis
	for expression, i in node.args {
		if _, is_missing := expression.derived.(^ast.Bad_Expr); is_missing {
			continue
		}
		argument := Argument {
			expression = expression,
			is_spread  = has_spread && node.ellipsis.pos.offset < expression.pos.offset && (i == 0 || node.args[i - 1].end.offset <= node.ellipsis.pos.offset),
		}
		if pair, is_pair := expression.derived.(^ast.Field_Value); is_pair {
			argument.name, _ = pair.field.derived.(^ast.Ident)
			argument.expression = pair.value
			argument.operand = check_value(c, scope, pair.value)
			append(&arguments, argument)
			continue
		}
		operand := check_expression(c, scope, expression)
		tuple, is_tuple := exact_variant(operand.type, Tuple)
		if is_tuple && operand.mode == .Value && len(tuple.types) > 1 {
			for type in tuple.types {
				append(&arguments, Argument{operand = {mode = .Value, type = type}})
			}
			continue
		}
		argument.operand = single_value(c, operand)
		append(&arguments, argument)
	}
	return arguments[:]
}

@(private)
parameter_of :: proc(procedure: ^Procedure, arguments: []Argument, index: int) -> int {
	if arguments[index].name != nil {
		return parameter_position(procedure, arguments[index].name.name, 0)
	}
	position := 0
	for argument in arguments[:index] {
		position += int(argument.name == nil)
	}
	return parameter_position(procedure, "", position)
}

parameter_position :: proc(procedure: ^Procedure, name: string, position: int) -> int {
	if name != "" {
		for parameter, i in procedure.parameters {
			if parameter.name == name {
				return i
			}
		}
		return -1
	}
	for parameter, i in procedure.parameters {
		if .Variadic in parameter.flags && position >= i {
			return i
		}
	}
	return position if position < len(procedure.parameters) else -1
}

@(private = "file")
settle_arguments :: proc(c: ^Program, scope: ^Scope, type: ^Type, arguments: []Argument) {
	procedure := variant_of(type, Procedure)
	if procedure == nil {
		return
	}
	for argument, i in arguments {
		position := parameter_of(procedure, arguments, i)
		if position < 0 {
			continue
		}
		parameter := procedure.parameters[position]
		target := type_of_argument(c, parameter, argument)
		if argument.name != nil {
			record(c, scope, argument.name, {mode = .Variable, type = parameter.type, symbol = parameter}, nil)
		}
		if argument.expression != nil && is_shaped_by_hint(argument.expression) {
			check_value(c, scope, argument.expression, target)
		} else if argument.expression != nil {
			expect_type(scope, argument.expression, target)
		}
	}
}

@(private)
expect_type :: proc(scope: ^Scope, expression: ^ast.Expr, expected: ^Type) {
	if scope.is_instance {
		return
	}
	if finding, is_known := scope.file.package_.memo[expression]; is_known {
		finding.expected = expected
	}
}

@(private = "file")
type_of_argument :: proc(c: ^Program, parameter: ^Symbol, argument: Argument) -> ^Type {
	type := type_of_symbol(c, parameter)
	if .Variadic in parameter.flags && !argument.is_spread && argument.name == nil {
		return element_of(type)
	}
	return type
}

is_shaped_by_hint :: proc(expression: ^ast.Expr) -> bool {
	if expression == nil {
		return false
	}
	#partial switch node in expression.derived {
	case ^ast.Implicit_Selector_Expr, ^ast.Bad_Expr, ^ast.Auto_Cast:
		return true
	case ^ast.Comp_Lit:
		return node.type == nil
	case ^ast.Paren_Expr:
		return is_shaped_by_hint(node.expr)
	case ^ast.Unary_Expr:
		return is_shaped_by_hint(node.expr)
	case ^ast.Binary_Expr:
		return !is_comparison(node.op.kind) && (is_shaped_by_hint(node.left) || is_shaped_by_hint(node.right))
	case ^ast.Ternary_If_Expr:
		return is_shaped_by_hint(node.x) || is_shaped_by_hint(node.y)
	case ^ast.Ternary_When_Expr:
		return is_shaped_by_hint(node.x) || is_shaped_by_hint(node.y)
	case ^ast.Or_Else_Expr:
		return is_shaped_by_hint(node.x) || is_shaped_by_hint(node.y)
	case ^ast.Type_Assertion:
		return is_inferred_count(node.type)
	}
	return false
}

@(private)
match_procedure :: proc(c: ^Program, scope: ^Scope, symbol: ^Symbol, type: ^Type, arguments: []Argument) -> Candidate {
	candidate := Candidate {
		symbol = symbol,
		type   = type,
	}
	procedure := variant_of(type, Procedure)
	if procedure == nil {
		return candidate
	}
	is_fitting := true
	positions := make([]int, len(arguments), context.temp_allocator)
	filled := make([]bool, len(procedure.parameters), context.temp_allocator)
	for _, i in arguments {
		positions[i] = parameter_of(procedure, arguments, i)
		if positions[i] < 0 {
			is_fitting = false
			continue
		}
		parameter := procedure.parameters[positions[i]]
		if filled[positions[i]] && .Variadic not_in parameter.flags {
			is_fitting = false
		}
		filled[positions[i]] = true
	}
	is_complete := true
	for parameter, i in procedure.parameters {
		is_complete &&= filled[i] || parameter.flags & {.Has_Default, .Variadic} != {}
	}

	if procedure.is_generic {
		bindings, is_inferred := infer_bindings(c, scope, procedure, arguments, positions)
		if !is_inferred {
			is_fitting = false
		}
		if len(bindings) > 0 {
			candidate.type = instantiate_procedure(c, symbol, type, bindings)
			procedure = variant_of(candidate.type, Procedure)
			if is_fitting && is_complete && !are_clauses_met(c, symbol, procedure.scope) {
				is_fitting = false
			}
		}
	}

	for argument, i in arguments {
		if positions[i] < 0 || positions[i] >= len(procedure.parameters) {
			continue
		}
		parameter := procedure.parameters[positions[i]]
		distance := argument_distance(c, scope, parameter, argument)
		if distance < 0 {
			is_fitting = false
			continue
		}
		candidate.fit += fit_of(distance, .Variadic in parameter.flags && !argument.is_spread && argument.name == nil)
	}
	if is_fitting {
		candidate.suitability = .Applicable if is_complete else .Incomplete
	}
	return candidate
}

@(private = "file")
fit_of :: proc(distance: int, is_variadic: bool) -> int {
	penalty := distance * distance
	if is_variadic {
		penalty += distance + 1
	}
	return max(3 * MAX_DISTANCE * MAX_DISTANCE + 1 - penalty, 0)
}

@(private = "file")
argument_distance :: proc(c: ^Program, scope: ^Scope, parameter: ^Symbol, argument: Argument) -> int {
	if parameter.kind == .Type {
		return 0 if argument.operand.mode == .Type else -1
	}
	target := type_of_argument(c, parameter, argument)
	if argument.expression != nil && is_shaped_by_hint(argument.expression) && !is_known(argument.operand.type) {
		return shaped_distance(c, argument.expression, target)
	}
	if !is_known(argument.operand.type) && argument.operand.mode != .Type {
		return UNKNOWN_DISTANCE if argument.operand.mode != .Group else 1
	}
	if .Any_Int in parameter.flags && .Integer in families_of(argument.operand.type) {
		direct := distance_to(c, argument.operand, target)
		return direct if direct >= 0 else MAX_DISTANCE
	}
	if .No_Broadcast in parameter.flags && is_array_like(target) && !is_array_like(argument.operand.type) {
		return -1
	}
	return distance_to(c, argument.operand, target)
}

@(private = "file")
shaped_distance :: proc(c: ^Program, expression: ^ast.Expr, target: ^Type) -> int {
	if !is_known(target) {
		return UNKNOWN_DISTANCE
	}
	base := base_type(target)
	#partial switch node in ast.unparen_expr(expression).derived {
	case ^ast.Implicit_Selector_Expr:
		if node.field == nil || node.field.name == "_" {
			return 1 if is(target, Enum) else -1
		}
		if find_enum_value(target, node.field.name) != nil {
			return 1
		}
		if found := variant_of(target, Union); found != nil {
			for variant in variants_of(c, found) {
				if find_enum_value(variant, node.field.name) != nil {
					return 2
				}
			}
		}
		return -1
	case ^ast.Comp_Lit:
		#partial switch variant in base.variant {
		case Struct, Array, Enumerated_Array, Slice, Dynamic_Array, Fixed_Dynamic_Array, Map, Bit_Set, Bit_Field, Matrix, Soa, Union:
			return 1
		case Basic:
			return 1 if len(node.elems) == 0 else -1
		}
		return 1 if len(node.elems) == 0 else -1
	case ^ast.Unary_Expr:
		if node.op.kind == .And {
			pointer := variant_of(target, Pointer)
			return shaped_distance(c, node.expr, pointer.element) if pointer != nil else -1
		}
		return shaped_distance(c, node.expr, target)
	}
	return UNKNOWN_DISTANCE
}

@(private)
distance_to :: proc(c: ^Program, operand: Operand, target: ^Type, depth := 0) -> int {
	if depth > 8 || !is_known(target) {
		return UNKNOWN_DISTANCE
	}
	if operand.mode == .Type {
		return 4 if is_basic(target, .Typeid) else -1
	}
	#partial switch operand.mode {
	case .Builtin, .Import, .No_Value, .Label:
		return -1
	}
	type := operand.type
	if are_identical(c, type, target) {
		return 0
	}
	source, destination := base_type(type), base_type(target)
	if source == nil || destination == nil {
		return UNKNOWN_DISTANCE
	}
	#partial switch basic_kind_of(source) {
	case .Untyped_Uninit:
		return 1
	case .Untyped_Nil:
		return 1 if has_nil(destination) else -1
	}
	if is_untyped(source) {
		if is_basic(destination, .Any) {
			return 10
		}
		if _, is_basic_target := destination.variant.(Basic); is_basic_target {
			return untyped_distance(c, operand, source, destination) if !are_identical(c, default_type(source), destination) else 1
		}
		if enumeration, is_enum := destination.variant.(Enum); is_enum {
			_ = enumeration
			return -1
		}
	}
	if are_identical(c, source, destination) && (!is_named(type) || !is_named(target)) {
		return 1
	}
	if levels := subtype_depth(c, type, target); levels > 0 {
		return 4 + levels
	}
	if is_basic(destination, .Rawptr) && (is(source, Pointer) || is(source, Multi_Pointer)) {
		return 5
	}
	if a, b := variant_of(source, Pointer), variant_of(destination, Multi_Pointer); a != nil && b != nil && are_identical(c, a.element, b.element) {
		return 4
	}
	if a, b := variant_of(source, Multi_Pointer), variant_of(destination, Pointer); a != nil && b != nil && are_identical(c, a.element, b.element) {
		return 4
	}
	if found, is_union := &destination.variant.(Union); is_union {
		if distance := union_distance(c, operand, found, depth); distance >= 0 {
			return distance
		}
	}
	if is(destination, Procedure) && is(source, Procedure) && are_procedures_compatible(c, source, destination) {
		return 3
	}
	if is_array_like(destination) || is_simd(destination) {
		if distance := distance_to(c, operand, element_of(destination), depth + 1); distance >= 0 {
			return distance + (7 if is(destination, Matrix) else 6)
		}
	}
	if is_basic(destination, .Any) {
		return 10
	}
	return -1
}

@(private = "file")
is_named :: proc(type: ^Type) -> bool {
	#partial switch variant in type.variant {
	case Named, Basic:
		return true
	}
	return false
}

@(private)
is_simd :: proc(type: ^Type) -> bool {
	array := variant_of(type, Array)
	return array != nil && array.is_simd
}

@(private = "file")
untyped_distance :: proc(c: ^Program, operand: Operand, source, destination: ^Type) -> int {
	target := families_of(destination)
	if operand.mode == .Constant && operand.value != nil && !is_representable(c, operand.value, destination) {
		return -1
	}
	is_constant := operand.mode == .Constant
	#partial switch basic_kind_of(source) {
	case .Untyped_Bool:
		return 1 if .Boolean in target else -1
	case .Untyped_Integer, .Untyped_Rune:
		if .Integer in target {
			return 2
		}
		return 3 if is_constant && target & {.Float, .Complex, .Quaternion} != {} else -1
	case .Untyped_Float:
		if .Float in target {
			return 2
		}
		if is_constant && .Integer in target {
			return 3 if operand.value != nil else -1
		}
		return 2 if is_constant && target & {.Complex, .Quaternion} != {} else -1
	case .Untyped_Complex:
		return 1 if .Complex in target else 2 if .Quaternion in target else -1
	case .Untyped_Quaternion:
		return 1 if .Quaternion in target else -1
	case .Untyped_String:
		return 1 if .String in target else -1
	}
	return -1
}

@(private = "file")
union_distance :: proc(c: ^Program, operand: Operand, found: ^Union, depth: int) -> int {
	variants := variants_of(c, found)
	for variant in variants {
		if are_identical(c, variant, operand.type) {
			return 1
		}
	}
	if len(variants) == 1 {
		distance := distance_to(c, operand, variants[0], depth + 1)
		return distance + 2 if distance >= 0 else -1
	}
	if !is_untyped(operand.type) {
		return -1
	}
	best, best_count := -1, 0
	for variant in variants {
		distance := distance_to(c, operand, variant, depth + 1)
		if distance >= 0 && (best < 0 || distance < best) {
			best, best_count = distance, 1
		} else if distance == best {
			best_count += 1
		}
	}
	return best + 2 if best >= 0 && best_count == 1 else -1
}

@(private = "file")
are_procedures_compatible :: proc(c: ^Program, source, destination: ^Type) -> bool {
	a, b := variant_of(source, Procedure), variant_of(destination, Procedure)
	if a.is_generic || b.is_generic {
		return len(a.parameters) == len(b.parameters) && len(a.results) == len(b.results)
	}
	if len(a.parameters) != len(b.parameters) || len(a.results) != len(b.results) || a.convention != b.convention {
		return false
	}
	for parameter, i in a.parameters {
		given, wanted := type_of_symbol(c, parameter), type_of_symbol(c, b.parameters[i])
		if !are_identical(c, given, wanted) && !is_subtype(c, wanted, given) {
			return false
		}
	}
	for result, i in a.results {
		given, wanted := type_of_symbol(c, result), type_of_symbol(c, b.results[i])
		if !are_identical(c, given, wanted) && !is_subtype(c, given, wanted) {
			return false
		}
	}
	return true
}

@(private)
is_subtype :: proc(c: ^Program, source, target: ^Type) -> bool {
	return subtype_depth(c, source, target) > 0
}

@(private = "file")
subtype_depth :: proc(c: ^Program, source, target: ^Type, depth := 1) -> int {
	if depth > MAX_USING_DEPTH {
		return 0
	}
	is_source_pointer, is_target_pointer := is(source, Pointer), is(target, Pointer)
	inner := dereferenced(source)
	if !is(inner, Struct) {
		return 0
	}
	for field in fields_of(c, inner) {
		if field.flags & {.Using, .Subtype} == {} {
			continue
		}
		type := type_of_symbol(c, field)
		if are_identical(c, type, target) {
			return depth
		}
		if is_source_pointer && is_target_pointer && are_identical(c, type, dereferenced(target)) {
			return depth
		}
		next := pointer_to(c, type) if is_source_pointer && is_target_pointer && !is(type, Pointer) else type
		if found := subtype_depth(c, next, target, depth + 1); found > 0 {
			return found
		}
	}
	return 0
}

@(private = "file")
check_group_call :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, group: ^Symbol, receiver: ^Argument) -> Operand {
	arguments := collect_arguments(c, scope, node, receiver)
	members := members_of_group(c, group)
	candidates := make([]Candidate, len(members), c.owner.allocator)
	for member, i in members {
		candidates[i] = match_procedure(c, scope, member, type_of_symbol(c, member), arguments)
		candidates[i].position = i
	}
	slice.stable_sort_by(candidates, is_better)
	resolution := Call_Resolution {
		group      = group,
		candidates = candidates,
		outcome    = outcome_of(c, candidates),
	}
	remember_call(c, scope, node, resolution)
	if resolution.outcome != .Selected && len(candidates) != 1 {
		return shared_result(c, resolution)
	}
	selected := candidates[0]
	record_callee(c, scope, node.expr, {mode = .Value, type = selected.type, symbol = selected.symbol})
	settle_arguments(c, scope, selected.type, arguments)
	return result_of_call(c, selected.type)
}

@(private = "file")
is_better :: proc(a, b: Candidate) -> bool {
	if a.suitability != b.suitability {
		return a.suitability > b.suitability
	}
	if a.fit != b.fit {
		return a.fit > b.fit
	}
	return !is_generic_candidate(a) && is_generic_candidate(b)
}

@(private)
is_generic_candidate :: proc(candidate: Candidate) -> bool {
	procedure := variant_of(candidate.symbol.type, Procedure) if candidate.symbol != nil else nil
	return procedure != nil && procedure.is_generic
}

@(private = "file")
outcome_of :: proc(c: ^Program, candidates: []Candidate) -> Outcome {
	if len(candidates) == 0 || candidates[0].suitability == .Mismatch {
		return .None
	}
	if len(candidates) == 1 || is_better(candidates[0], candidates[1]) {
		return .Selected
	}
	return .Selected if candidates[0].symbol == candidates[1].symbol else .Ambiguous
}

@(private = "file")
shared_result :: proc(c: ^Program, resolution: Call_Resolution) -> Operand {
	result: Operand
	for candidate, i in resolution.candidates {
		if i > 0 && resolution.outcome == .Ambiguous && is_better(resolution.candidates[0], candidate) {
			break
		}
		next := result_of_call(c, candidate.type)
		if i > 0 && !are_identical(c, result.type, next.type) {
			return INVALID
		}
		result = next
	}
	return result
}

@(private = "file")
record_callee :: proc(c: ^Program, scope: ^Scope, expression: ^ast.Expr, operand: Operand) {
	record(c, scope, expression, operand, nil)
	#partial switch node in expression.derived {
	case ^ast.Selector_Expr:
		record(c, scope, node.field, operand, nil)
	case ^ast.Paren_Expr:
		record_callee(c, scope, node.expr, operand)
	}
}

@(private)
members_of_group :: proc(c: ^Program, group: ^Symbol) -> []^Symbol {
	if group == nil {
		return nil
	}
	members := make([dynamic]^Symbol, 0, 16, context.temp_allocator)
	collect_members(c, group, &members, 0)
	return members[:]
}

@(private)
collect_members :: proc(c: ^Program, group: ^Symbol, members: ^[dynamic]^Symbol, depth: int) {
	resolve_symbol(c, group)
	if depth > MAX_USING_DEPTH {
		return
	}
	if group.alias != nil && group.kind == .Group {
		collect_members(c, group.alias, members, depth + 1)
		return
	}
	declaration, is_declaration := group.node.derived.(^ast.Value_Decl)
	if !is_declaration || group.index >= len(declaration.values) {
		return
	}
	node, is_group := ast.unparen_expr(declaration.values[group.index]).derived.(^ast.Proc_Group)
	if !is_group {
		return
	}
	previous := c.owner
	c.owner = group.scope.owner
	defer c.owner = previous
	for argument in node.args {
		operand := check_expression(c, group.scope, argument)
		if operand.symbol == nil {
			continue
		}
		member := unaliased(operand.symbol)
		if member.kind == .Group {
			collect_members(c, member, members, depth + 1)
		} else if member.kind == .Procedure && !slice.contains(members[:], member) {
			append(members, member)
		}
	}
}

@(private)
unaliased :: proc(symbol: ^Symbol) -> ^Symbol {
	current := symbol
	for _ in 0 ..< MAX_DEPTH {
		if current == nil || current.alias == nil || current.kind != .Procedure && current.kind != .Group && current.kind != .Builtin {
			return current
		}
		current = current.alias
	}
	return current
}

@(private = "file")
check_directive_call :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr, directive: ^ast.Basic_Directive, hint: ^Type) -> Operand {
	switch directive.name {
	case "config":
		if len(node.args) < 2 {
			return INVALID
		}
		return check_configuration(c, scope, node)
	case "defined":
		if len(node.args) == 0 {
			return INVALID
		}
		operand := check_expression(c, scope, node.args[0])
		return {mode = .Constant, type = basic(.Untyped_Bool), value = operand.mode != .Invalid}
	}
	for argument, i in node.args {
		if directive.name == "caller_expression" {
			record_quoted_parameter(c, scope, argument)
			continue
		}
		operand := check_expression(c, scope, argument)
		if directive.name == "load" && i == 1 && operand.mode == .Type {
			return {mode = .Optional_Ok, type = operand.type}
		}
	}
	switch directive.name {
	case "load":
		return {mode = .Optional_Ok, type = slice_of(c, basic(.U8))}
	case "load_directory":
		return {mode = .Value, type = slice_of(c, runtime_type(c, "Load_Directory_File"))}
	case "load_hash", "hash":
		return {mode = .Constant, type = basic(.Untyped_Integer)}
	case "exists":
		return {mode = .Constant, type = basic(.Untyped_Bool)}
	case "assert":
		return {mode = .No_Value}
	case "location":
		return {mode = .Value, type = runtime_type(c, "Source_Code_Location")}
	case "caller_expression":
		return {mode = .Value, type = basic(.String)}
	}
	return INVALID
}

@(private = "file")
record_quoted_parameter :: proc(c: ^Program, scope: ^Scope, argument: ^ast.Expr) {
	if ident := ident_of(argument) or_else nil; ident != nil {
		record(c, scope, ident, operand_of_symbol(c, find_name(c, scope, ident.name, -1)), nil)
	}
}

@(private = "file")
check_configuration :: proc(c: ^Program, scope: ^Scope, node: ^ast.Call_Expr) -> Operand {
	default := check_value(c, scope, node.args[1])
	name, is_ident := node.args[0].derived.(^ast.Ident)
	if !is_ident {
		return default
	}
	text, is_defined := defined_value(c, name.name)
	if !is_defined {
		return default
	}
	switch text {
	case "true":
		return {mode = .Constant, type = basic(.Untyped_Bool), value = true}
	case "false":
		return {mode = .Constant, type = basic(.Untyped_Bool), value = false}
	}
	if number := parse_integer(text); number != nil {
		return {mode = .Constant, type = basic(.Untyped_Integer), value = number}
	}
	if number := parse_float(text); number != nil {
		return {mode = .Constant, type = basic(.Untyped_Float), value = number}
	}
	return {mode = .Constant, type = basic(.Untyped_String), value = text}
}

@(private)
defined_value :: proc(c: ^Program, name: string) -> (value: string, is_defined: bool) {
	for define in c.settings.defines {
		if define.name == name {
			return define.value, true
		}
	}
	for flag in c.settings.check_flags {
		if !strings.has_prefix(flag, "-define:") {
			continue
		}
		defined, separator, given := strings.partition(flag[len("-define:"):], "=")
		if defined == name && separator != "" {
			return given, true
		}
	}
	return "", false
}

