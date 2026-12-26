package completion

import "../../sema"
import "../../syntax"
import "../../trace"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
SELECTOR_BONUS :: 250

@(private = "file")
FIELD_BONUS :: 400

@(private = "file")
VARIANT_BONUS :: 400

@(private)
offer_selectors :: proc(c: ^Completer) {
	trace.zone("completion: offer selectors")
	dot := c.lexemes[len(c.lexemes) - 1].start
	c.expected = expected_type(c, len(c.lexemes) - 2, dot)
	offer_expected_values(c, dot)
}

@(private)
expected_type :: proc(c: ^Completer, last, position: int) -> ^sema.Type {
	trace.zone("completion: expected type")
	starts_element := kind_at(c, last) == .Comma || kind_at(c, last) == .Open_Brace
	if literal := enclosing_literal(c); literal != nil && starts_element {
		operand, _ := sema.operand_between(c.session, c.ctx.file, literal.pos.offset, literal.end.offset)
		if base := sema.base_type(operand.type); base != nil {
			if array, is_enumerated := base.variant.(sema.Enumerated_Array); is_enumerated {
				c.is_key = true
				return array.index
			}
		}
	}
	return sema.expected_type_at(c.session, c.ctx.file, position)
}

@(private)
offer_expected_values :: proc(c: ^Completer, position: int) {
	trace.zone("completion: offer expected values")
	handled := handled_values(c, position)
	for value, i in selectable_values(c, c.expected) {
		if value.name in handled {
			continue
		}
		candidate := Candidate {
			label  = value.name,
			kind   = .Enum_Member,
			symbol = value,
			order  = i32(i),
			insert = named_value(c, value.name) if c.is_key else value.name,
		}
		if c.slot != .Selector {
			candidate.label = strings.concatenate({".", value.name})
			candidate.filter = value.name
			candidate.insert = strings.concatenate({".", candidate.insert})
		}
		offer(c, candidate, SELECTOR_BONUS)
	}
}

@(private = "file")
selectable_values :: proc(c: ^Completer, type: ^sema.Type) -> []^sema.Symbol {
	base := sema.base_type(type)
	if base == nil {
		return nil
	}
	#partial switch variant in base.variant {
	case sema.Enum:
		return variant.values
	case sema.Array:
		return enum_values_of(variant.element)
	case sema.Enumerated_Array:
		return enum_values_of(variant.element)
	case sema.Union:
		values := make([dynamic]^sema.Symbol, context.temp_allocator)
		for inner in sema.variants_in(c.session, type) {
			append(&values, ..enum_values_of(inner))
		}
		return values[:]
	}
	return nil
}

@(private = "file")
handled_values :: proc(c: ^Completer, position: int) -> (names: map[string]bool) {
	names = make(map[string]bool, context.temp_allocator)
	if literal := enclosing_literal(c); literal != nil {
		add_selected_names(&names, literal.elems, position)
		return
	}
	if clauses := enclosing_cases(c); is_in_case(c) {
		for clause in clauses {
			add_selected_names(&names, clause.list, position)
		}
	}
	return
}

@(private = "file")
add_selected_names :: proc(names: ^map[string]bool, expressions: []^ast.Expr, position: int) {
	for expression in expressions {
		if expression == nil || expression.pos.offset <= position && position <= expression.end.offset {
			continue
		}
		selected := expression
		if pair, is_pair := expression.derived.(^ast.Field_Value); is_pair {
			selected = pair.field
		}
		#partial switch node in selected.derived {
		case ^ast.Implicit_Selector_Expr:
			if node.field != nil {
				names[node.field.name] = true
			}
		case ^ast.Selector_Expr:
			if node.field != nil {
				names[node.field.name] = true
			}
		}
	}
}

@(private = "file")
is_in_case :: proc(c: ^Completer) -> bool {
	return innermost(c).is_case && is_block(innermost(c).bracket)
}

@(private = "file")
enclosing_literal :: proc(c: ^Completer) -> ^ast.Comp_Lit {
	level := innermost(c)
	if level.bracket != .Literal {
		return nil
	}
	opening := c.lexemes[level.opening].start
	#reverse for node in syntax.path_at(c.ctx.file, opening, context.temp_allocator) {
		if literal, is_literal := node.derived.(^ast.Comp_Lit); is_literal && literal.open.offset == opening {
			return literal
		}
	}
	return nil
}

@(private = "file")
enclosing_cases :: proc(c: ^Completer) -> []^ast.Case_Clause {
	body: ^ast.Stmt
	#reverse for node in syntax.path_at(c.ctx.file, c.start, context.temp_allocator) {
		#partial switch statement in node.derived {
		case ^ast.Switch_Stmt:
			body = statement.body
		case ^ast.Type_Switch_Stmt:
			body = statement.body
		case:
			continue
		}
		break
	}
	if body == nil {
		return nil
	}
	block, is_a_block := body.derived.(^ast.Block_Stmt)
	if !is_a_block {
		return nil
	}
	clauses := make([dynamic]^ast.Case_Clause, context.temp_allocator)
	for statement in block.stmts {
		if clause, is_clause := statement.derived.(^ast.Case_Clause); is_clause {
			append(&clauses, clause)
		}
	}
	return clauses[:]
}

@(private)
offer_fields_to_measure :: proc(c: ^Completer) -> (is_measuring: bool) {
	trace.zone("completion: offer fields to measure")
	level := innermost(c)
	if level.commas != 1 || level.opening == 0 || text_of(c, c.lexemes[level.opening - 1]) != "offset_of" {
		return false
	}
	call := sema.call_at(c.session, c.ctx.file, c.start)
	if call.node == nil || len(call.node.args) == 0 {
		return false
	}
	record := call.node.args[0]
	operand, _ := sema.operand_between(c.session, c.ctx.file, record.pos.offset, record.end.offset)
	if operand.mode != .Type {
		return false
	}
	for member, i in sema.members_of(c.session, operand.type, context.temp_allocator) {
		if member.method_name == "" && .Enum_Value not_in member.symbol.flags {
			offer(c, {label = member.symbol.name, kind = .Field, symbol = member.symbol, order = i32(i)}, FIELD_BONUS)
		}
	}
	c.slot = .None
	return true
}

@(private)
offer_unroll_parameters :: proc(c: ^Completer) {
	trace.zone("completion: offer unroll parameters")
	level := innermost(c)
	if level.bracket != .Directive_Call || level.opening == 0 || text_of(c, c.lexemes[level.opening - 1]) != "unroll" {
		return
	}
	for i := level.opening + 1; i < len(c.lexemes); i += 1 {
		if text_of(c, c.lexemes[i]) == "tail" && c.lexemes[i].start < c.start {
			return
		}
	}
	previous := len(c.lexemes) - 1
	for previous > level.opening && c.lexemes[previous].start >= c.start {
		previous -= 1
	}
	switch text_of(c, c.lexemes[previous]) {
	case "(", ",":
		offer(c, {label = "tail", insert = named_value(c, "tail"), kind = .Field}, FIELD_BONUS)
	}
}

@(private)
offer_fields :: proc(c: ^Completer) -> (are_values_excluded: bool) {
	trace.zone("completion: offer fields")
	literal := enclosing_literal(c)
	if literal == nil {
		return false
	}
	operand, _ := sema.operand_between(c.session, c.ctx.file, literal.pos.offset, literal.end.offset)
	given := make(map[string]bool, context.temp_allocator)
	for element in literal.elems {
		if element.pos.offset <= c.start && c.start <= element.end.offset {
			continue
		}
		pair, is_pair := element.derived.(^ast.Field_Value)
		if !is_pair {
			return false
		}
		if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
			given[ident.name] = true
		}
	}
	base := sema.base_type(operand.type)
	if base == nil {
		return false
	}
	#partial switch _ in base.variant {
	case sema.Struct, sema.Bit_Field:
	case:
		return false
	}
	members := sema.members_of(c.session, operand.type, context.temp_allocator)
	holding := make(map[string]bool, context.temp_allocator)
	for member in members {
		if member.method_name == "" && member.symbol.name in given {
			for step in member.path {
				holding[step.name] = true
			}
		}
	}
	fields: for member, i in members {
		if member.method_name != "" || member.symbol.name in given || member.symbol.name in holding {
			continue
		}
		for step in member.path {
			if step.name in given || is_held_by_pointer(c, step) {
				continue fields
			}
		}
		offer(c, {label = member.symbol.name, insert = named_value(c, member.symbol.name), kind = .Field, symbol = member.symbol, order = i32(i)}, FIELD_BONUS)
	}
	return len(given) > 0
}

@(private = "file")
is_held_by_pointer :: proc(c: ^Completer, field: ^sema.Symbol) -> bool {
	base := sema.base_type(sema.type_of(c.session, field))
	if base == nil {
		return false
	}
	_, is_pointer := base.variant.(sema.Pointer)
	return is_pointer
}

@(private)
is_assigned :: proc(c: ^Completer) -> bool {
	return is_followed_by(c, "=")
}

@(private)
named_value :: proc(c: ^Completer, name: string) -> string {
	return name if is_assigned(c) else strings.concatenate({name, " = "})
}

@(private = "file")
enclosing_switch :: proc(c: ^Completer) -> ^ast.Node {
	#reverse for node in syntax.path_at(c.ctx.file, c.start, context.temp_allocator) {
		#partial switch _ in node.derived {
		case ^ast.Switch_Stmt, ^ast.Type_Switch_Stmt:
			return node
		}
	}
	return nil
}

@(private)
is_in_type_switch :: proc(c: ^Completer) -> bool {
	statement := enclosing_switch(c)
	if statement == nil {
		return false
	}
	_, is_type_switch := statement.derived.(^ast.Type_Switch_Stmt)
	return is_type_switch
}

@(private)
offer_missing_variants :: proc(c: ^Completer) -> (has_variants: bool) {
	trace.zone("completion: offer missing variants")
	statement := enclosing_switch(c).derived.(^ast.Type_Switch_Stmt)
	tag, is_tag := statement.tag.derived.(^ast.Assign_Stmt)
	if !is_tag || len(tag.rhs) == 0 {
		return false
	}
	operand, _ := sema.operand_between(c.session, c.ctx.file, tag.rhs[0].pos.offset, tag.rhs[0].end.offset)
	variants := sema.variants_in(c.session, operand.type)
	if len(variants) == 0 {
		return false
	}
	handled := make([dynamic]string, context.temp_allocator)
	for clause in enclosing_cases(c) {
		for expression in clause.list {
			if expression.end.offset < c.start || expression.pos.offset > c.start {
				append(&handled, c.text[expression.pos.offset:expression.end.offset])
			}
		}
	}
	for variant, i in variants {
		if !is_nameable(variant) {
			continue
		}
		name := type_in_code(c, variant)
		if !slice.contains(handled[:], name) {
			offer(c, {label = name, kind = kind_of_type(variant), order = i32(i)}, VARIANT_BONUS)
		}
	}
	find_visible_names(c)
	for visible in c.visible {
		if visible.symbol.kind == .Import {
			offer(c, {label = visible.symbol.name, kind = .Module, symbol = visible.symbol})
		}
	}
	return true
}
