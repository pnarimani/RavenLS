package sema

import "../syntax"
import "core:odin/ast"

Span :: struct {
	start, end: int,
}

@(private)
EVERYTHING :: Span{0, max(int)}

@(private)
Visit :: struct {
	c:         ^Program,
	span:      Span,
	innermost: ^Scope,
	offsets:   []int,
	dead:      ^Dead_Code,
}

@(private)
touches :: proc(v: ^Visit, node: ^ast.Node) -> bool {
	if node == nil {
		return false
	}
	start, end := syntax.extent_of(node)
	end = max(start, end)
	return start <= v.span.end && v.span.start <= end && (v.offsets == nil || is_any_within(v.offsets, start, end))
}

@(private = "file")
starts_after :: proc(v: ^Visit, statement: ^ast.Stmt) -> bool {
	start, _ := syntax.extent_of(statement)
	return start > v.span.end
}

@(private)
visit_declarations :: proc(v: ^Visit, file: ^Package_File, statements: []^ast.Stmt) {
	for statement in statements {
		if statement == nil || v.c.is_aborted {
			continue
		}
		if starts_after(v, statement) {
			return
		}
		#partial switch node in statement.derived {
		case ^ast.Value_Decl:
			if !touches(v, node) {
				continue
			}
			make_room_while_visiting(v.c)
			v.innermost = file.scope
			visit_attributes(v, scope_of_attributes(v.c, file.scope, node), node.attributes[:])
			for name in node.names {
				ident := ident_of(name) or_continue
				if index := declaration_at(file, ident); index != NO_DECLARATION {
					symbol := symbol_of_declaration(v.c, file, index)
					record(v.c, file.scope, ident, operand_of_symbol(v.c, symbol), nil)
				}
			}
			visit_value_parts(v, file.scope, node)
		case ^ast.When_Stmt:
			if touches(v, node) {
				v.innermost = file.scope
				visit_expression(v, file.scope, node.cond)
				visit_declarations(v, file, {node.body, node.else_stmt})
			}
		case ^ast.Block_Stmt:
			visit_declarations(v, file, node.stmts)
		case ^ast.Foreign_Block_Decl:
			if touches(v, node) {
				v.innermost = file.scope
				visit_attributes(v, file.scope, node.attributes[:])
				visit_expression(v, scope_of_library(v.c, file.scope, node), node.foreign_library)
				visit_declarations(v, file, {node.body})
			}
		case ^ast.Foreign_Import_Decl:
			if touches(v, node) {
				if node.name != nil {
					if index := declaration_at(file, node.name); index != NO_DECLARATION {
						record(v.c, file.scope, node.name, operand_of_symbol(v.c, symbol_of_declaration(v.c, file, index)), nil)
					}
				}
				visit_attributes(v, file.scope, node.attributes[:])
				for path in node.fullpaths {
					visit_expression(v, file.scope, path)
				}
			}
		case ^ast.Expr_Stmt:
			if touches(v, node) {
				visit_expression(v, file.scope, node.expr)
			}
		}
	}
}

@(private)
declaration_at :: proc(file: ^Package_File, ident: ^ast.Node) -> int {
	low, high := 0, len(file.table.all)
	for low < high {
		middle := (low + high) / 2
		if file.table.all[middle].offset < ident.pos.offset {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low if low < len(file.table.all) && file.table.all[low].ident == ident else NO_DECLARATION
}

@(private = "file")
visit_attributes :: proc(v: ^Visit, scope: ^Scope, attributes: []^ast.Attribute) {
	for attribute in attributes {
		if !touches(v, attribute) {
			continue
		}
		for element in attribute.elems {
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				visit_expression(v, scope, pair.value, type_of_attribute(v.c, pair))
			}
		}
	}
}

@(private = "file")
scope_of_attributes :: proc(c: ^Program, scope: ^Scope, node: ^ast.Value_Decl) -> ^Scope {
	if len(node.attributes) == 0 || len(node.values) == 0 {
		return scope
	}
	literal, is_procedure := node_as(node.values[0], ^ast.Proc_Lit)
	if !is_procedure || literal.type == nil {
		return scope
	}
	resolve_declared(c, scope, node)
	signature, is_known := known_scope(scope, literal.type)
	return create_scope(c, .Attributes, signature, node) if is_known else scope
}

@(private = "file")
resolve_declared :: proc(c: ^Program, scope: ^Scope, node: ^ast.Value_Decl) {
	if scope.kind != .File {
		for symbol in scope.symbols {
			if symbol.node == node {
				resolve_symbol(c, symbol)
			}
		}
		return
	}
	for name in node.names {
		ident := ident_of(name) or_continue
		if index := declaration_at(scope.file, ident); index != NO_DECLARATION {
			resolve_symbol(c, symbol_of_declaration(c, scope.file, index))
		}
	}
}

@(private = "file")
scope_of_library :: proc(c: ^Program, scope: ^Scope, node: ^ast.Foreign_Block_Decl) -> ^Scope {
	library := ident_of(node.foreign_library) or_else nil
	if library == nil || node.body == nil {
		return scope
	}
	for statement in statements_of(node.body) {
		declaration := node_as(statement, ^ast.Value_Decl) or_continue
		if len(declaration.values) == 0 {
			continue
		}
		literal := node_as(declaration.values[0], ^ast.Proc_Lit) or_continue
		if literal.type == nil || !names_parameter(literal.type.params, library.name) && !names_parameter(literal.type.results, library.name) {
			continue
		}
		resolve_declared(c, scope, declaration)
		if signature, is_known := known_scope(scope, literal.type); is_known {
			return create_scope(c, .Attributes, signature, node)
		}
	}
	return scope
}

@(private = "file")
names_parameter :: proc(list: ^ast.Field_List, name: string) -> bool {
	if list == nil {
		return false
	}
	for field in list.list {
		for expression in field.names {
			if ident, is_ident := ident_of(expression); is_ident && ident.name == name {
				return true
			}
		}
	}
	return false
}

@(private = "file")
type_of_attribute :: proc(c: ^Program, pair: ^ast.Field_Value) -> ^Type {
	if _, is_implicit := node_as(pair.value, ^ast.Implicit_Selector_Expr); !is_implicit {
		return nil
	}
	ident := ident_of(pair.field) or_else nil
	if ident == nil {
		return nil
	}
	switch ident.name {
	case "synchronizes", "synchronizes_shared":
		return intrinsics_type(c, "Atomic_Memory_Order")
	case "futex":
		return intrinsics_type(c, "Futex_Operation")
	}
	return nil
}

@(private = "file")
visit_value_parts :: proc(v: ^Visit, scope: ^Scope, node: ^ast.Value_Decl) {
	visit_expression(v, scope, node.type)
	declared := resolve_type(v.c, scope, node.type) if node.type != nil else nil
	for value in node.values {
		visit_expression(v, scope, value, declared)
	}
}

@(private)
scope_of_block :: proc(c: ^Program, parent: ^Scope, node: ^ast.Node, statements: []^ast.Stmt) -> ^Scope {
	scope, is_known := known_scope(parent, node)
	if is_known {
		return scope
	}
	scope = open_scope(c, .Block, parent, node)
	declare_statements(c, scope, statements)
	forget_unfinished(c, parent, node)
	return scope
}

@(private = "file")
known_scope :: proc(parent: ^Scope, node: ^ast.Node) -> (scope: ^Scope, is_known: bool) {
	if parent.is_instance {
		return
	}
	scope, is_known = parent.file.package_.scopes[node]
	return
}

@(private = "file")
open_scope :: proc(c: ^Program, kind: Scope_Kind, parent: ^Scope, node: ^ast.Node) -> ^Scope {
	scope := create_scope(c, kind, parent, node)
	if !parent.is_instance {
		parent.file.package_.scopes[node] = scope
	}
	return scope
}

@(private = "file")
declare_statements :: proc(c: ^Program, scope: ^Scope, statements: []^ast.Stmt) {
	for statement in statements {
		declare_constants(c, scope, statement)
	}
	for statement in statements {
		declare_statement(c, scope, statement)
	}
}

@(private = "file")
declare_constants :: proc(c: ^Program, scope: ^Scope, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Value_Decl:
		if !node.is_mutable {
			declare_values(scope, node, 0)
		}
	case ^ast.Foreign_Block_Decl:
		if body, is_block := node_as(node.body, ^ast.Block_Stmt); is_block {
			first := len(scope.symbols)
			for inner in body.stmts {
				if declaration, is_declaration := inner.derived.(^ast.Value_Decl); is_declaration {
					declare_values(scope, declaration, 0)
				}
			}
			for symbol in scope.symbols[first:] {
				symbol.foreign_block = node
			}
		}
	}
}

@(private = "file")
declare_statement :: proc(c: ^Program, scope: ^Scope, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Value_Decl:
		if node.is_mutable {
			visible_from := max(node.end.offset, node.pos.offset + 1)
			if len(node.values) > 0 {
				visible_from = max(visible_from, node.values[len(node.values) - 1].end.offset)
			}
			declare_values(scope, node, visible_from)
			if node.is_using && len(scope.symbols) > 0 {
				append(&scope.usings, Used_Members{symbol = scope.symbols[len(scope.symbols) - 1], visible_from = visible_from})
			}
		}
	case ^ast.Using_Stmt:
		for expression in node.list {
			append(&scope.usings, Used_Members{expression = expression, visible_from = node.end.offset})
		}
	case ^ast.When_Stmt:
		if body := active_branch(c, scope, node); body != nil {
			declare_statements(c, scope, statements_of(body))
		}
	case ^ast.Tag_Stmt:
		declare_statement(c, scope, node.stmt)
	}
}

@(private = "file")
declare_values :: proc(scope: ^Scope, node: ^ast.Value_Decl, visible_from: int) {
	for name, i in node.names {
		ident := ident_of(name) or_continue
		declare(scope, {name = ident.name, kind = .Variable if node.is_mutable else .Constant, ident = ident, node = node, index = i, visible_from = visible_from})
	}
}

@(private)
active_branch :: proc(c: ^Program, scope: ^Scope, node: ^ast.When_Stmt) -> ^ast.Stmt {
	if is_condition_met(c, scope, node.cond, is_else = false) {
		return node.body
	}
	if inner, is_chain := node_as(node.else_stmt, ^ast.When_Stmt); is_chain {
		return active_branch(c, scope, inner)
	}
	return node.else_stmt
}

@(private)
statements_of :: proc(statement: ^ast.Stmt) -> []^ast.Stmt {
	block, is_block := statement.derived.(^ast.Block_Stmt)
	return block.stmts if is_block else nil
}

@(private = "file")
declare_label :: proc(v: ^Visit, scope: ^Scope, label: ^ast.Expr, node: ^ast.Node) {
	ident, is_ident := ident_of(label)
	if !is_ident {
		visit_expression(v, scope, label)
		return
	}
	for symbol in scope.symbols {
		if symbol.kind == .Label && symbol.ident == ident {
			return
		}
	}
	symbol := declare(scope, {name = ident.name, kind = .Label, state = .Resolved, ident = ident, node = node})
	record(v.c, scope, ident, {mode = .Label, symbol = symbol}, nil)
}

@(private = "file")
visit_block :: proc(v: ^Visit, parent: ^Scope, node: ^ast.Block_Stmt, statements: []^ast.Stmt) {
	scope := scope_of_block(v.c, parent, node, statements)
	declare_label(v, scope, node.label, node)
	v.innermost = scope
	visit_statements(v, scope, statements)
}

@(private = "file")
visit_statements :: proc(v: ^Visit, scope: ^Scope, statements: []^ast.Stmt) {
	for statement in statements {
		if statement != nil && starts_after(v, statement) {
			return
		}
		visit_statement(v, scope, statement)
	}
}

@(private = "file")
visit_statement :: proc(v: ^Visit, scope: ^Scope, statement: ^ast.Stmt) {
	c := v.c
	if statement == nil || c.is_aborted {
		return
	}
	defer skip_too_deep(c)
	if !touches(v, statement) || !begin_step(c) {
		return
	}
	defer end_step(c)
	#partial switch node in statement.derived {
	case ^ast.Expr_Stmt:
		visit_expression(v, scope, node.expr)
	case ^ast.Tag_Stmt:
		visit_statement(v, scope, node.stmt)
	case ^ast.Defer_Stmt:
		visit_statement(v, scope, node.stmt)
	case ^ast.Assign_Stmt:
		visit_assignment(v, scope, node)
	case ^ast.Value_Decl:
		visit_local(v, scope, node)
	case ^ast.Block_Stmt:
		visit_block(v, scope, node, node.stmts)
	case ^ast.If_Stmt:
		inner := visit_header(v, scope, node, node.label, node.init)
		visit_expression(v, inner, node.cond, basic(.Bool))
		visit_statement(v, inner, node.body)
		visit_statement(v, inner, node.else_stmt)
	case ^ast.When_Stmt:
		visit_expression(v, scope, node.cond)
		visit_when(v, scope, node)
	case ^ast.For_Stmt:
		visit_unroll_arguments(v, scope, node.unroll_args)
		inner := visit_header(v, scope, node, node.label, node.init)
		visit_expression(v, inner, node.cond, basic(.Bool))
		visit_statement(v, inner, node.post)
		visit_statement(v, inner, node.body)
	case ^ast.Range_Stmt:
		visit_unroll_arguments(v, scope, node.unroll_args)
		visit_loop(v, scope, node, node.label, node.init, node.vals, node.expr, node.body)
	case ^ast.Switch_Stmt:
		inner := visit_header(v, scope, node, node.label, node.init)
		visit_expression(v, inner, node.cond)
		subject := check_value(c, inner, node.cond) if node.cond != nil else Operand{type = basic(.Bool)}
		for clause in statements_of(node.body) if node.body != nil else nil {
			visit_clause(v, inner, clause, default_type(subject.type))
		}
	case ^ast.Type_Switch_Stmt:
		visit_type_switch(v, scope, node)
	case ^ast.Return_Stmt:
		visit_return(v, scope, node)
	case ^ast.Branch_Stmt:
		if node.label != nil {
			record_label(c, scope, node.label)
		}
	case ^ast.Using_Stmt:
		for expression in node.list {
			visit_expression(v, scope, expression)
		}
	case ^ast.Foreign_Block_Decl:
		visit_attributes(v, scope, node.attributes[:])
		visit_expression(v, scope_of_library(v.c, scope, node), node.foreign_library)
		if node.body != nil {
			visit_statements(v, scope, statements_of(node.body))
		}
	}
}

@(private = "file")
visit_unroll_arguments :: proc(v: ^Visit, scope: ^Scope, arguments: []^ast.Expr) {
	for argument in arguments {
		pair, is_named := node_as(argument, ^ast.Field_Value)
		if !is_named {
			visit_expression(v, scope, argument)
			continue
		}
		ident := ident_of(pair.field) or_else nil
		expected := intrinsics_type(v.c, "Unroll_Tail") if ident != nil && ident.name == "tail" else nil
		visit_expression(v, scope, pair.value, expected)
	}
}

@(private = "file")
visit_header :: proc(v: ^Visit, parent: ^Scope, node: ^ast.Node, label: ^ast.Expr, init: ^ast.Stmt) -> ^Scope {
	if label == nil && init == nil {
		return parent
	}
	scope, is_known := known_scope(parent, node)
	if !is_known {
		scope = open_scope(v.c, .Block, parent, node)
		declare_statements(v.c, scope, {init})
	}
	declare_label(v, scope, label, node)
	v.innermost = scope
	visit_statement(v, scope, init)
	return scope
}

@(private = "file")
visit_when :: proc(v: ^Visit, scope: ^Scope, node: ^ast.When_Stmt) {
	if v.dead != nil {
		record_dead(v.c, v.dead, scope, node)
	}
	is_met := is_condition_met(v.c, scope, node.cond, is_else = false)
	if node.body != nil {
		visit_branch(v, scope, node.body, is_met)
	}
	if node.else_stmt == nil {
		return
	}
	if inner, is_chain := node.else_stmt.derived.(^ast.When_Stmt); is_chain && !is_met {
		visit_statement(v, scope, inner)
		return
	}
	visit_branch(v, scope, node.else_stmt, !is_met)
}

@(private = "file")
visit_branch :: proc(v: ^Visit, scope: ^Scope, branch: ^ast.Stmt, is_active: bool) {
	if is_active {
		visit_statements(v, scope, statements_of(branch))
		return
	}
	if _, is_chain := node_as(branch, ^ast.When_Stmt); is_chain {
		visit_statement(v, scope_of_block(v.c, scope, branch, {branch}), branch)
		return
	}
	visit_statement(v, scope, branch)
}

@(private = "file")
visit_loop :: proc(v: ^Visit, parent: ^Scope, node: ^ast.Node, label: ^ast.Expr, init: ^ast.Stmt, values: []^ast.Expr, expression: ^ast.Expr, body: ^ast.Stmt) {
	outer := visit_header(v, parent, node, label, init)
	visit_expression(v, outer, expression)
	if body == nil {
		return
	}
	inner, is_known := known_scope(outer, body)
	if !is_known {
		inner = open_scope(v.c, .Block, outer, body)
		for value, i in values {
			ident := ident_of(value) or_continue
			declare(inner, {name = ident.name, kind = .Variable, ident = ident, node = node, index = i, scope = outer})
		}
	}
	for symbol in inner.symbols {
		if symbol.node == node && in_span(v, symbol.ident) {
			record(v.c, inner, symbol.ident, operand_of_symbol(v.c, symbol), nil)
		}
	}
	if block, is_block := body.derived.(^ast.Block_Stmt); is_block {
		if !is_known {
			declare_statements(v.c, inner, block.stmts)
			forget_unfinished(v.c, outer, body)
		}
		if touches(v, block) {
			v.innermost = inner
			visit_statements(v, inner, block.stmts)
		}
		return
	}
	visit_statement(v, inner, body)
}

@(private = "file")
in_span :: proc(v: ^Visit, node: ^ast.Node) -> bool {
	return node != nil && node.pos.offset <= v.span.end && v.span.start <= node.end.offset
}

@(private = "file")
visit_clause :: proc(v: ^Visit, parent: ^Scope, statement: ^ast.Stmt, subject: ^Type) {
	clause, is_clause := statement.derived.(^ast.Case_Clause)
	if !is_clause || !touches_clause(v, clause) {
		return
	}
	for expression in clause.list {
		visit_expression(v, parent, expression, subject)
	}
	scope := scope_of_block(v.c, parent, clause, clause.body)
	if clause.terminator.pos.offset < v.span.end {
		v.innermost = scope
	}
	visit_statements(v, scope, clause.body)
}

@(private = "file")
touches_clause :: proc(v: ^Visit, clause: ^ast.Case_Clause) -> bool {
	return clause.pos.offset <= v.span.end
}

@(private = "file")
visit_type_switch :: proc(v: ^Visit, parent: ^Scope, node: ^ast.Type_Switch_Stmt) {
	c := v.c
	scope := visit_header(v, parent, node, node.label, nil)
	tag, is_tag := node_as(node.tag, ^ast.Assign_Stmt)
	if !is_tag || len(tag.rhs) == 0 {
		return
	}
	visit_expression(v, scope, tag.rhs[0])
	subject := check_value(c, scope, tag.rhs[0])
	ident := ident_of(tag.lhs[0]) or_else nil if len(tag.lhs) > 0 else nil
	if ident != nil && ident.name != "_" {
		holder, is_known := known_scope(scope, tag)
		if !is_known {
			holder = open_scope(c, .Block, scope, tag)
			declare(holder, {name = ident.name, kind = .Variable, state = .Resolved, ident = ident, node = node, type = subject.type})
			forget_unfinished(c, scope, tag)
		}
		record(c, scope, ident, operand_of_symbol(c, holder.symbols[0]), nil)
	}
	for statement in statements_of(node.body) if node.body != nil else nil {
		clause, is_clause := statement.derived.(^ast.Case_Clause)
		if !is_clause || !touches_clause(v, clause) {
			continue
		}
		for expression in clause.list {
			visit_expression(v, scope, expression)
		}
		inner, is_known := known_scope(scope, clause)
		if !is_known {
			inner = open_scope(c, .Block, scope, clause)
			if ident != nil {
				type := subject.type
				if len(clause.list) == 1 && !is_nil_literal(clause.list[0]) {
					type = resolve_type(c, scope, clause.list[0])
				}
				declare(inner, {name = ident.name, kind = .Variable, state = .Resolved, ident = ident, node = node, type = type})
			}
			declare_statements(c, inner, clause.body)
			forget_unfinished(c, scope, clause)
		}
		if clause.terminator.pos.offset < v.span.end {
			v.innermost = inner
		}
		visit_statements(v, inner, clause.body)
	}
}

@(private = "file")
is_nil_literal :: proc(expression: ^ast.Expr) -> bool {
	ident, is_ident := expression.derived.(^ast.Ident)
	return is_ident && ident.name == "nil"
}

@(private = "file")
visit_return :: proc(v: ^Visit, scope: ^Scope, node: ^ast.Return_Stmt) {
	types: []^Type
	if procedure := variant_of(scope.procedure, Procedure); procedure != nil {
		types = result_types_of(v.c, procedure)
	}
	for result, i in node.results {
		if pair, is_pair := result.derived.(^ast.Field_Value); is_pair {
			visit_expression(v, scope, pair.value)
			continue
		}
		visit_expression(v, scope, result, types[i] if i < len(types) else nil)
	}
}

@(private = "file")
visit_assignment :: proc(v: ^Visit, scope: ^Scope, node: ^ast.Assign_Stmt) {
	for target in node.lhs {
		visit_expression(v, scope, target)
	}
	for value, i in node.rhs {
		expected: ^Type
		if len(node.lhs) == len(node.rhs) || i < len(node.lhs) {
			expected = check_value(v.c, scope, node.lhs[i]).type
		}
		#partial switch node.op.kind {
		case .Shl_Eq, .Shr_Eq:
			expected = nil
		}
		visit_expression(v, scope, value, expected)
	}
}

@(private = "file")
visit_local :: proc(v: ^Visit, scope: ^Scope, node: ^ast.Value_Decl) {
	visit_attributes(v, scope_of_attributes(v.c, scope, node), node.attributes[:])
	for name in node.names {
		ident, is_ident := ident_of(name)
		if !is_ident {
			visit_expression(v, scope, name)
			continue
		}
		for symbol in scope.symbols {
			if symbol.ident == ident {
				record(v.c, scope, ident, operand_of_symbol(v.c, symbol), nil)
			}
		}
	}
	visit_value_parts(v, scope, node)
}

@(private)
visit_expression :: proc(v: ^Visit, scope: ^Scope, expression: ^ast.Expr, expected: ^Type = nil) {
	if expression == nil || v.c.is_aborted || !touches(v, expression) {
		return
	}
	if _, is_known := scope.file.package_.memo[expression]; !is_known {
		check_expression(v.c, scope, expression, expected)
	} else if expected != nil {
		check_expression(v.c, scope, expression, expected)
	}
	skip_too_deep(v.c)
	visit_nested(v, scope, expression)
}

@(private = "file")
Nested :: struct {
	v:     ^Visit,
	scope: ^Scope,
	root:  ^ast.Node,
}

@(private = "file")
visit_nested :: proc(v: ^Visit, scope: ^Scope, expression: ^ast.Node) {
	nested := Nested{v, scope, expression}
	visitor := ast.Visitor {
		visit = visit_nested_node,
		data  = &nested,
	}
	ast.walk(&visitor, expression)
}

@(private = "file")
visit_nested_node :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	nested := (^Nested)(visitor.data)
	v, scope := nested.v, nested.scope
	if v.c.is_aborted || !touches(v, node) {
		return nil
	}
	#partial switch value in node.derived {
	case ^ast.Proc_Lit:
		visit_procedure(v, scope, value)
		return nil
	case ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Bit_Field_Type, ^ast.Proc_Type:
		visit_type_node(v, scope, (^ast.Expr)(node))
		return nil
	case ^ast.Asm_Template:
		visit_assembly(v, scope, value)
		return nil
	case ^ast.Selector_Expr:
		visit_nested(v, scope, value.expr)
		return nil
	case ^ast.Selector_Call_Expr:
		if value.call == nil {
			return nil
		}
		check_unknown(v, scope, value)
		visit_nested(v, scope, value.expr)
		for argument in value.call.args {
			visit_nested(v, scope, argument)
		}
		return nil
	case ^ast.Implicit_Selector_Expr, ^ast.Basic_Directive, ^ast.Basic_Lit:
		return nil
	case ^ast.Field_Value:
		if _, is_name := value.field.derived.(^ast.Ident); !is_name {
			visit_nested(v, scope, value.field)
		}
		visit_nested(v, scope, value.value)
		return nil
	case ^ast.Or_Branch_Expr:
		visit_nested(v, scope, value.expr)
		return nil
	case ^ast.Call_Expr:
		if directive, is_directive := value.expr.derived.(^ast.Basic_Directive); is_directive && directive.name == "config" {
			for argument in value.args[min(1, len(value.args)):] {
				visit_nested(v, scope, argument)
			}
			return nil
		}
	case ^ast.Poly_Type:
		if value.specialization != nil {
			visit_nested(v, scope, value.specialization)
		}
		return nil
	}
	if is_expression(node) {
		check_unknown(v, scope, (^ast.Expr)(node))
	}
	return visitor
}

@(private = "file")
is_expression :: proc(node: ^ast.Node) -> bool {
	#partial switch value in node.derived {
	case ^ast.Ident, ^ast.Unary_Expr, ^ast.Binary_Expr, ^ast.Call_Expr, ^ast.Index_Expr, ^ast.Slice_Expr, ^ast.Paren_Expr, ^ast.Deref_Expr, ^ast.Comp_Lit, ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr, ^ast.Or_Else_Expr, ^ast.Or_Return_Expr, ^ast.Type_Assertion, ^ast.Type_Cast, ^ast.Auto_Cast, ^ast.Pointer_Type, ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Map_Type, ^ast.Matrix_Type, ^ast.Bit_Set_Type, ^ast.Multi_Pointer_Type, ^ast.Distinct_Type:
		return true
	}
	return false
}

@(private = "file")
check_unknown :: proc(v: ^Visit, scope: ^Scope, expression: ^ast.Expr) {
	if _, is_known := scope.file.package_.memo[expression]; !is_known {
		check_expression(v.c, scope, expression)
		skip_too_deep(v.c)
	}
}

@(private = "file")
visit_procedure :: proc(v: ^Visit, scope: ^Scope, node: ^ast.Proc_Lit) {
	c := v.c
	type := resolve_procedure_type(c, scope, node.type, nil)
	procedure := variant_of(type, Procedure)
	if procedure == nil {
		return
	}
	visit_signature(v, procedure)
	for clause in node.where_clauses {
		if touches(v, clause) {
			v.innermost = procedure.scope
		}
		visit_expression(v, procedure.scope, clause)
	}
	if node.body == nil || !touches(v, node.body) {
		return
	}
	v.innermost = procedure.scope
	make_room_while_visiting(c)
	visit_statement(v, procedure.scope, body_of(scope.file.package_, scope.file.file, node))
}

@(private = "file")
visit_signature :: proc(v: ^Visit, procedure: ^Procedure) {
	if !touches(v, procedure.node) {
		return
	}
	v.innermost = procedure.scope
	for list, i in ([]^ast.Field_List{procedure.node.params, procedure.node.results}) {
		if list == nil {
			continue
		}
		symbols := procedure.parameters if i == 0 else procedure.results
		visit_fields(v, procedure.scope, list, symbols)
	}
}

@(private = "file")
visit_fields :: proc(v: ^Visit, scope: ^Scope, list: ^ast.Field_List, symbols: []^Symbol) {
	for symbol in symbols {
		if symbol.ident != nil && in_span(v, symbol.ident) {
			record(v.c, scope, symbol.ident, operand_of_symbol(v.c, symbol), nil)
		}
	}
	for field in list.list {
		if field.type != nil && touches(v, field.type) {
			resolve_type(v.c, scope, field.type.derived.(^ast.Ellipsis).expr if is_ellipsis(field.type) else field.type)
			visit_nested(v, scope, field.type)
		}
		if field.default_value != nil {
			visit_expression(v, scope, field.default_value, resolve_type(v.c, scope, field.type) if field.type != nil else nil)
		}
	}
}

@(private = "file")
is_ellipsis :: proc(expression: ^ast.Expr) -> bool {
	_, found := expression.derived.(^ast.Ellipsis)
	return found
}

@(private = "file")
visit_type_node :: proc(v: ^Visit, outer: ^Scope, expression: ^ast.Expr) {
	c := v.c
	scope := outer
	if parameters := record_parameters(expression); parameters != nil {
		scope = record_scope(c, outer, expression, parameters)
		v.innermost = scope
		visit_fields(v, scope, parameters, scope.symbols[:])
	}
	#partial switch node in expression.derived {
	case ^ast.Struct_Type:
		type, _ := check_type_node(c, scope, node)
		if node.fields != nil && type != nil {
			fields := type.variant.(Struct).fields
			visit_fields(v, fields[0].scope if len(fields) > 0 else scope, node.fields, fields)
		}
		visit_expression(v, scope, node.align)
		visit_expression(v, scope, node.min_field_align)
		visit_expression(v, scope, node.max_field_align)
		for clause in node.where_clauses {
			visit_expression(v, scope, clause)
		}
	case ^ast.Union_Type:
		visit_expression(v, scope, node.align)
		for variant in node.variants {
			visit_expression(v, scope, variant)
		}
		for clause in node.where_clauses {
			visit_expression(v, scope, clause)
		}
	case ^ast.Enum_Type:
		type, _ := check_type_node(c, scope, node)
		visit_expression(v, scope, node.base_type)
		if type == nil {
			return
		}
		for value in type.variant.(Enum).values {
			if !touches(v, value.node) {
				continue
			}
			record(c, scope, value.ident, operand_of_symbol(c, value), nil)
			if pair, is_pair := value.node.derived.(^ast.Field_Value); is_pair {
				visit_expression(v, value.scope, pair.value, type)
			}
		}
	case ^ast.Bit_Field_Type:
		type, _ := check_type_node(c, scope, node)
		visit_expression(v, scope, node.backing_type)
		if type == nil {
			return
		}
		for field in type.variant.(Bit_Field).fields {
			if !touches(v, field.node) {
				continue
			}
			record(c, scope, field.ident, operand_of_symbol(c, field), nil)
			source := field.node.derived.(^ast.Bit_Field_Field)
			visit_expression(v, field.scope, source.type)
			visit_expression(v, field.scope, source.bit_size)
		}
	case ^ast.Proc_Type:
		if procedure := variant_of(resolve_procedure_type(c, scope, node, nil), Procedure); procedure != nil {
			visit_signature(v, procedure)
		}
	}
}

@(private = "file")
visit_assembly :: proc(v: ^Visit, scope: ^Scope, node: ^ast.Asm_Template) {
	procedure := variant_of(resolve_procedure_type(v.c, scope, node.type, nil), Procedure)
	if procedure == nil {
		return
	}
	visit_signature(v, procedure)
	inner, is_known := known_scope(procedure.scope, node)
	if !is_known {
		inner = open_scope(v.c, .Block, procedure.scope, node)
		for spec in node.specs {
			if spec.name != nil && find_in_scope(v.c, procedure.scope, spec.name.name, -1) == nil {
				type := resolve_type(v.c, scope, spec.type) if spec.type != nil else nil
				declare(inner, {name = spec.name.name, kind = .Variable, state = .Resolved, ident = spec.name, node = spec, type = type})
			}
		}
		forget_unfinished(v.c, procedure.scope, node)
	}
	for spec in node.specs {
		visit_expression(v, inner, spec.name)
		visit_expression(v, inner, spec.tied_name)
		visit_expression(v, inner, spec.type)
		visit_expression(v, inner, spec.value)
	}
	for statement in node.instructions {
		operands: []^ast.Expr
		#partial switch instruction in statement.derived {
		case ^ast.Asm_Instruction:
			operands = instruction.operands
		case ^ast.Asm_Directive:
			operands = instruction.operands
		}
		for operand in operands {
			visit_nested(v, inner, operand)
		}
	}
}

@(private = "file")
is_iterator :: proc(type: ^Type) -> bool {
	results, is_tuple := exact_variant(type, Tuple)
	return is_tuple && len(results.types) > 0 && .Boolean in families_of(results.types[len(results.types) - 1])
}

@(private)
resolve_loop_variable :: proc(c: ^Program, symbol: ^Symbol, expression: ^ast.Expr, count: int) {
	operand := check_expression(c, symbol.scope, expression)
	if !is_iterator(operand.type) {
		operand = single_value(c, operand)
	}
	index := symbol.index
	if binary, is_binary := ast.unparen_expr(expression).derived.(^ast.Binary_Expr); is_binary {
		#partial switch binary.op.kind {
		case .Ellipsis, .Range_Half, .Range_Full:
			symbol.type = default_type(operand.type) if index == 0 else basic(.Int)
			return
		}
	}
	if operand.type == nil {
		return
	}
	if tuple, is_tuple := operand.type.variant.(Tuple); is_tuple {
		symbol.type = tuple.types[index] if index < len(tuple.types) else nil
		return
	}
	if operand.mode == .Type {
		symbol.type = operand.type if index == 0 else basic(.Int)
		return
	}
	base := base_type(dereferenced(operand.type))
	if base == nil {
		return
	}
	#partial switch variant in base.variant {
	case Basic:
		if .String in variant.families {
			symbol.type = basic(.Rune) if index == 0 else basic(.Int)
		} else if .Boolean in variant.families || is_untyped(base) {
			symbol.type = default_type(operand.type)
		}
	case Map:
		symbol.type = variant.key if index == 0 else variant.value
	case Enumerated_Array:
		symbol.type = variant.element if index == 0 else variant.index
	case:
		symbol.type = element_of(base) if index == 0 else basic(.Int)
	}
}
