package sema

import "../index"
import "../syntax"
import "../trace"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

Receiver :: struct {
	operand:     Operand,
	type:        ^Type,
	form:        string,
	shape:       string,
	is_local:    bool,
	can_address: bool,
	can_slice:   bool,
	has_context: bool,
	in_body:     bool,
	needs_value: bool,
	package_:    ^Package,
	scope:       ^Scope,
	path:        string,
	inlined:     string,
}

receiver_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> (receiver: Receiver, ok: bool) {
	trace.zone("sema: receiver between", file.path)
	place := visit_range(session, file, start, end) or_return
	c := place.v.c
	for node, i in place.path {
		if node.pos.offset != start || node.end.offset != end {
			continue
		}
		finding := place.file.package_.memo[node]
		if finding == nil {
			continue
		}
		operand := operand_of_finding(finding)
		#partial switch operand.mode {
		case .Value, .Variable, .Constant, .Optional_Ok:
		case:
			return
		}
		if tuple, is_tuple := exact_variant(operand.type, Tuple); is_tuple && operand.mode == .Value && len(tuple.types) != 1 {
			return
		}
		if operand.mode == .Optional_Ok && is_intrinsic_call(c, place.file.package_, node) || has_generic_argument(place.file.package_, node) {
			return
		}
		operand = single_value(c, operand)
		if operand.type == nil || is(operand.type, Generic) {
			return
		}
		receiver.operand = operand
		receiver.type = default_type(operand.type)
		receiver.package_ = place.file.package_
		receiver.scope = place.file.scope
		receiver.path = file.path
		expression := (^ast.Expr)(node)
		receiver.can_address = can_address(place.file.package_, expression)
		receiver.can_slice = receiver.can_address && !is_compound_literal(expression) && !is_within_map_element(place.file.package_, expression)
		receiver.in_body, receiver.has_context = surroundings_of(c, place.path[:i], start)
		receiver.inlined = inlined_name(place.path[:i])
		form := strings.builder_make(context.temp_allocator)
		if !write_form(c, &form, receiver.type, &receiver.is_local, 0) {
			return
		}
		receiver.form = strings.to_string(form)
		receiver.shape = shape_of(c, receiver.type, receiver.form)
		return receiver, !c.is_aborted
	}
	return
}

takes_receiver :: proc(session: ^Session, receiver: Receiver, directory, name: string, adjustment: index.Adjustment, allocator := context.temp_allocator) -> (required: []string, takes_more, ok: bool) {
	trace.zone("sema: takes receiver", name)
	c := program_of(session)
	c.owner = &c.scratch
	package_ := package_at(c, directory)
	load_package(c, package_)
	symbol := find_package_symbol(c, package_, name)
	if symbol == nil && package_ == receiver.package_ {
		if in_program := file_named(package_, receiver.path); in_program != nil {
			symbol = find_file_symbol(c, in_program, name)
		}
	}
	if symbol == nil {
		return
	}
	resolve_symbol(c, symbol)
	symbol = unaliased(symbol)
	operand := adjusted(c, receiver.operand, adjustment)
	if symbol.kind != .Group {
		required, takes_more, ok = try_receiver(c, receiver, symbol, operand, allocator)
		return
	}
	names := make([dynamic]string, allocator)
	for member in members_of_group(c, symbol) {
		member_required, member_takes_more := try_receiver(c, receiver, member, operand, allocator) or_continue
		ok = true
		takes_more ||= member_takes_more
		if len(member_required) > 0 {
			append(&names, member_required[0])
		}
	}
	if len(names) > 0 {
		required = make([]string, 1, allocator)
		required[0] = names[0]
		for other in names {
			if other != names[0] {
				required[0] = ""
			}
		}
	}
	return required, takes_more, ok && !c.is_aborted
}

@(private = "file")
try_receiver :: proc(c: ^Program, receiver: Receiver, symbol: ^Symbol, operand: Operand, allocator := context.allocator) -> (required: []string, takes_more, ok: bool) {
	if symbol.kind != .Procedure {
		return
	}
	type := type_of_symbol(c, symbol)
	procedure := variant_of(type, Procedure)
	if procedure == nil || len(procedure.parameters) == 0 || !receiver.has_context && procedure.convention == "odin" {
		return
	}
	if receiver.needs_value && (procedure.is_diverging || len(procedure.results) == 0) {
		return
	}
	first := procedure.parameters[0]
	if .Polymorphic in first.flags && first.kind != .Type && operand.mode != .Constant {
		return
	}
	candidate := match_procedure(c, symbol.scope, symbol, type, {{operand = operand}})
	if candidate.suitability == .Mismatch {
		return
	}
	if procedure.is_generic && candidate.type != type {
		instance := variant_of(candidate.type, Procedure)
		is_unbound := strings.contains_rune(receiver.form, '$')
		if instance == nil || !are_clauses_met(c, symbol, instance.scope, is_unbound) {
			return
		}
	}
	found := make([dynamic]string, allocator)
	for parameter in procedure.parameters[1:] {
		if parameter.flags & {.Has_Default, .Variadic} == {} {
			append(&found, parameter.name)
		}
	}
	return found[:], len(procedure.parameters) > 1, !c.is_aborted
}

@(private = "file")
is_intrinsic_call :: proc(c: ^Program, package_: ^Package, node: ^ast.Node) -> bool {
	call := node_as(node, ^ast.Call_Expr) or_return
	callee := package_.memo[call.expr]
	return callee != nil && callee.symbol != nil && is_intrinsics(c, callee.symbol.package_)
}

@(private = "file")
has_generic_argument :: proc(package_: ^Package, node: ^ast.Node) -> bool {
	call := node_as(node, ^ast.Call_Expr) or_return
	for argument in call.args {
		if finding := package_.memo[argument]; finding != nil && finding.type != nil && is(finding.type, Generic) {
			return true
		}
	}
	return false
}

@(private = "file")
adjusted :: proc(c: ^Program, operand: Operand, adjustment: index.Adjustment) -> Operand {
	switch adjustment {
	case .None:
	case .Address:
		return {mode = .Value, type = pointer_to(c, operand.type)}
	case .Dereference:
		return {mode = .Variable, type = dereferenced(operand.type)}
	case .Slice:
		return {mode = .Value, type = slice_of(c, element_of(dereferenced(operand.type)))}
	}
	return operand
}

@(private = "file")
file_named :: proc(package_: ^Package, path: string) -> ^Package_File {
	for &file in package_.files {
		if file.file.path == path {
			return &file
		}
	}
	return nil
}

@(private = "file")
surroundings_of :: proc(c: ^Program, path: []^ast.Node, offset: int) -> (in_body, has_context: bool) {
	#reverse for node, i in path {
		literal := node_as(node, ^ast.Proc_Lit) or_continue
		if literal.body == nil || literal.body.pos.offset >= offset {
			return
		}
		has_context = convention_of(c, literal.type, nil) == "odin" || is_given_context(path[i + 1:], offset)
		return true, has_context
	}
	return
}

@(private)
is_given_context :: proc(scopes: []^ast.Node, offset: int) -> bool {
	for node in scopes {
		#partial switch scope in node.derived {
		case ^ast.Block_Stmt:
			if assigns_context(scope.stmts, offset) {
				return true
			}
		case ^ast.Case_Clause:
			if assigns_context(scope.body, offset) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
assigns_context :: proc(statements: []^ast.Stmt, offset: int) -> bool {
	for statement in statements {
		if statement == nil || statement.pos.offset >= offset {
			continue
		}
		#partial switch node in statement.derived {
		case ^ast.Assign_Stmt:
			for target in node.lhs {
				if implicit, is_implicit := target.derived.(^ast.Implicit); is_implicit && implicit.tok.kind == .Context && node.end.offset <= offset {
					return true
				}
			}
		case ^ast.When_Stmt:
			for body in ([]^ast.Stmt{node.body, node.else_stmt}) {
				if block, is_block := node_as(body, ^ast.Block_Stmt); is_block {
					if assigns_context(block.stmts, offset) {
						return true
					}
				} else if body != nil && assigns_context({body}, offset) {
					return true
				}
			}
		}
	}
	return false
}

@(private = "file")
inlined_name :: proc(path: []^ast.Node) -> string {
	#reverse for node, i in path {
		literal := node_as(node, ^ast.Proc_Lit) or_continue
		if literal.inlining != .Inline || i == 0 {
			return ""
		}
		declaration := node_as(path[i - 1], ^ast.Value_Decl) or_else nil
		if declaration == nil || len(declaration.names) != 1 {
			return ""
		}
		name := node_as(declaration.names[0], ^ast.Ident) or_else nil
		return name.name if name != nil else ""
	}
	return ""
}

@(private = "file")
is_compound_literal :: proc(expression: ^ast.Expr) -> bool {
	_, is_literal := ast.unparen_expr(expression).derived.(^ast.Comp_Lit)
	return is_literal
}

@(private = "file")
can_address :: proc(package_: ^Package, expression: ^ast.Expr) -> bool {
	#partial switch node in expression.derived {
	case ^ast.Paren_Expr:
		return can_address(package_, node.expr)
	case ^ast.Comp_Lit, ^ast.Deref_Expr:
		return true
	case ^ast.Ident:
		finding := package_.memo[expression]
		return finding != nil && is_addressable_symbol(finding.symbol)
	case ^ast.Selector_Expr:
		return can_address_selector(package_, node)
	case ^ast.Index_Expr:
		return can_address_element(package_, node)
	}
	return false
}

@(private = "file")
is_addressable_symbol :: proc(symbol: ^Symbol) -> bool {
	if symbol == nil || symbol.kind != .Variable && !(symbol.kind == .Parameter && .Result in symbol.flags) {
		return false
	}
	if symbol.node == nil {
		return true
	}
	#partial switch node in symbol.node.derived {
	case ^ast.Range_Stmt:
		return symbol.index < len(node.vals) && is_taken_by_reference(node.vals[symbol.index])
	case ^ast.Type_Switch_Stmt:
		tag, is_tag := node_as(node.tag, ^ast.Assign_Stmt)
		return is_tag && len(tag.lhs) > 0 && is_taken_by_reference(tag.lhs[0])
	}
	return true
}

@(private = "file")
is_taken_by_reference :: proc(value: ^ast.Expr) -> bool {
	if value == nil {
		return false
	}
	unary, is_unary := value.derived.(^ast.Unary_Expr)
	return is_unary && unary.op.kind == .And
}

@(private = "file")
can_address_selector :: proc(package_: ^Package, node: ^ast.Selector_Expr) -> bool {
	outer := package_.memo[node.expr]
	if outer == nil || node.field == nil {
		return false
	}
	if outer.mode == .Import {
		finding := package_.memo[node]
		return finding != nil && finding.symbol != nil && finding.symbol.kind == .Variable
	}
	base := base_type(outer.type)
	if base == nil {
		return false
	}
	if pointer, is_pointer := base.variant.(Pointer); is_pointer {
		return !is(pointer.element, Bit_Field)
	}
	#partial switch variant in base.variant {
	case Bit_Field:
		return false
	case Array:
		if len(node.field.name) != 1 {
			return false
		}
	}
	return can_address(package_, node.expr) && !is_within_map_element(package_, node.expr)
}

@(private = "file")
can_address_element :: proc(package_: ^Package, node: ^ast.Index_Expr) -> bool {
	outer := package_.memo[node.expr]
	if outer == nil || outer.mode == .Constant {
		return false
	}
	base := base_type(outer.type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case Pointer, Multi_Pointer, Slice, Dynamic_Array, Map:
		return true
	case Array, Enumerated_Array, Fixed_Dynamic_Array, Matrix:
		return can_address(package_, node.expr) && !is_within_map_element(package_, node.expr)
	}
	return false
}

@(private = "file")
is_within_map_element :: proc(package_: ^Package, expression: ^ast.Expr) -> bool {
	#partial switch node in ast.unparen_expr(expression).derived {
	case ^ast.Selector_Expr:
		outer := package_.memo[node.expr]
		return outer != nil && !is(outer.type, Pointer) && is_within_map_element(package_, node.expr)
	case ^ast.Index_Expr:
		outer := package_.memo[node.expr]
		if outer == nil {
			return false
		}
		base := base_type(dereferenced(outer.type))
		if base == nil {
			return false
		}
		#partial switch variant in base.variant {
		case Map:
			return true
		case Array, Enumerated_Array, Fixed_Dynamic_Array, Matrix:
			return !is(outer.type, Pointer) && is_within_map_element(package_, node.expr)
		}
	}
	return false
}

@(private = "file")
shape_of :: proc(c: ^Program, type: ^Type, form: string) -> string {
	pointer, is_pointer := type.variant.(Pointer)
	value := pointer.element if is_pointer else type
	base := base_type(value)
	if base == nil || base == value {
		return form
	}
	#partial switch _ in base.variant {
	case Basic, Array, Slice, Dynamic_Array, Fixed_Dynamic_Array, Map, Matrix:
		shape := strings.builder_make(context.temp_allocator)
		if is_pointer {
			strings.write_byte(&shape, '^')
		}
		is_local: bool
		if write_form(c, &shape, base, &is_local, 0) {
			return strings.to_string(shape)
		}
	}
	return form
}

@(private = "file")
write_form :: proc(c: ^Program, form: ^strings.Builder, type: ^Type, is_local: ^bool, depth: int) -> bool {
	if type == nil || depth > 16 {
		return false
	}
	next := depth + 1
	switch variant in type.variant {
	case Basic:
		if variant.kind == .Invalid || .Untyped in variant.families {
			return false
		}
		strings.write_string(form, variant.name)
	case Named:
		return write_named_form(c, form, variant, is_local, next)
	case Pointer:
		strings.write_byte(form, '^')
		return write_form(c, form, variant.element, is_local, next)
	case Multi_Pointer:
		strings.write_string(form, "[^]")
		return write_form(c, form, variant.element, is_local, next)
	case Soa_Pointer:
		return false
	case Array:
		if variant.is_simd {
			strings.write_string(form, "#simd")
		}
		write_count(form, variant.count, variant.generic_count)
		return write_form(c, form, variant.element, is_local, next)
	case Enumerated_Array:
		strings.write_string(form, "[$]")
		return write_form(c, form, variant.element, is_local, next)
	case Slice:
		strings.write_string(form, "[]")
		return write_form(c, form, variant.element, is_local, next)
	case Dynamic_Array:
		strings.write_string(form, "[dynamic]")
		return write_form(c, form, variant.element, is_local, next)
	case Fixed_Dynamic_Array:
		strings.write_string(form, "[dynamic;")
		if variant.generic_capacity != nil {
			strings.write_string(form, index.ANYTHING)
		} else {
			strings.write_i64(form, variant.capacity)
		}
		strings.write_byte(form, ']')
		return write_form(c, form, variant.element, is_local, next)
	case Soa:
		strings.write_string(form, "#soa")
		switch variant.kind {
		case .Fixed:
			write_count(form, variant.count, variant.generic_count)
		case .Slice:
			strings.write_string(form, "[]")
		case .Dynamic, .Fixed_Dynamic:
			strings.write_string(form, "[dynamic]")
		}
		return write_form(c, form, variant.element, is_local, next)
	case Map:
		strings.write_string(form, "map[")
		write_form(c, form, variant.key, is_local, next) or_return
		strings.write_byte(form, ']')
		return write_form(c, form, variant.value, is_local, next)
	case Matrix:
		strings.write_string(form, "matrix[")
		write_dimension(form, variant.rows, variant.generic_rows)
		strings.write_byte(form, ',')
		write_dimension(form, variant.columns, variant.generic_columns)
		strings.write_byte(form, ']')
		return write_form(c, form, variant.element, is_local, next)
	case Bit_Set:
		strings.write_string(form, "bit_set[")
		if variant.is_range || !write_form(c, form, variant.element, is_local, next) {
			strings.write_string(form, index.ANYTHING)
		}
		strings.write_byte(form, ']')
	case Struct:
		strings.write_string(form, "struct")
	case Union:
		strings.write_string(form, "union")
	case Enum:
		strings.write_string(form, "enum")
	case Bit_Field:
		strings.write_string(form, "bit_field")
	case Procedure:
		strings.write_string(form, "proc")
	case Generic:
		strings.write_string(form, index.ANYTHING)
	case Tuple:
		return false
	case:
		return false
	}
	return true
}

@(private = "file")
write_named_form :: proc(c: ^Program, form: ^strings.Builder, named: Named, is_local: ^bool, depth: int) -> bool {
	symbol := named.symbol
	if symbol == nil || symbol.package_ == nil {
		return write_form(c, form, named.base, is_local, depth)
	}
	is_local^ ||= symbol.scope != nil && symbol.scope.kind != .File
	if symbol.name == "Maybe" && symbol.package_ == runtime_package(c) {
		strings.write_string(form, "Maybe")
	} else {
		index.write_named_type(form, symbol.package_.directory, symbol.name)
	}
	for argument, i in named.arguments {
		strings.write_byte(form, '(' if i == 0 else ',')
		switch value in argument.value {
		case i128:
			fmt.sbprint(form, value)
		case nil:
			write_form(c, form, argument.type, is_local, depth) or_return
		case bool, f64, string, ^Type, ^Compound:
			strings.write_string(form, index.ANYTHING)
		}
	}
	if len(named.arguments) > 0 {
		strings.write_byte(form, ')')
	}
	return true
}

@(private = "file")
write_count :: proc(form: ^strings.Builder, count: i64, generic: ^Type) {
	strings.write_byte(form, '[')
	write_dimension(form, count, generic)
	strings.write_byte(form, ']')
}

@(private = "file")
write_dimension :: proc(form: ^strings.Builder, count: i64, generic: ^Type) {
	if generic != nil {
		strings.write_string(form, index.ANYTHING)
	} else {
		strings.write_i64(form, count)
	}
}
