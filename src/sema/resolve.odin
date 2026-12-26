package sema

import "core:odin/ast"
import "core:slice"

@(private)
type_of_symbol :: proc(c: ^Program, symbol: ^Symbol) -> ^Type {
	resolve_symbol(c, symbol)
	return symbol.type
}

@(private)
resolve_symbol :: proc(c: ^Program, symbol: ^Symbol) {
	if symbol.state != .Unresolved {
		return
	}
	if c.is_retrying || c.depth > MAX_DEPTH / 2 {
		try_symbol(c, symbol)
		return
	}
	limit := c.depth_limit
	c.depth_limit = c.depth + MAX_DEPTH / 2
	c.is_retrying = true
	defer {
		c.depth_limit = limit
		c.is_retrying = false
	}
	waiting := make([dynamic]^Symbol, context.temp_allocator)
	append(&waiting, symbol)
	for len(waiting) > 0 && !c.is_aborted {
		current := waiting[len(waiting) - 1]
		try_symbol(c, current)
		if !c.is_too_deep {
			pop(&waiting)
			continue
		}
		skip_too_deep(c)
		if slice.contains(waiting[:], c.blocked) {
			current.state = .Resolved
			pop(&waiting)
		} else {
			append(&waiting, c.blocked)
		}
	}
}

@(private = "file")
try_symbol :: proc(c: ^Program, symbol: ^Symbol) {
	if symbol.state != .Unresolved || !begin_step(c) {
		return
	}
	defer end_step(c)
	outer := c.resolving
	c.resolving = symbol
	defer c.resolving = outer
	before := symbol^
	previous_owner := c.owner
	c.owner = symbol.scope.owner
	symbol.state = .Resolving

	if .Enum_Value in symbol.flags {
		resolve_enum_value(c, symbol)
	} else {
		resolve_node(c, symbol)
	}

	c.owner = previous_owner
	if c.is_aborted {
		half_done := symbol.type
		symbol^ = before
		if half_done != nil && is_named_by(half_done, symbol) {
			symbol.type = half_done
		}
		return
	}
	symbol.state = .Resolved
}

@(private = "file")
resolve_node :: proc(c: ^Program, symbol: ^Symbol) {
	#partial switch node in symbol.node.derived {
	case ^ast.Value_Decl:
		if node.is_mutable {
			resolve_variable(c, symbol, node)
		} else {
			resolve_constant(c, symbol, node)
		}
	case ^ast.Field:
		resolve_field(c, symbol, node)
	case ^ast.Bit_Field_Field:
		symbol.type = resolve_type(c, symbol.scope, node.type)
	case ^ast.Range_Stmt:
		if node.unroll && symbol.index == LANE_INDEX {
			symbol.type = basic(.Int)
			return
		}
		resolve_loop_variable(c, symbol, node.expr, len(node.vals))
	}
}

@(private = "file")
LANE_INDEX :: 2

@(private = "file")
is_named_by :: proc(type: ^Type, symbol: ^Symbol) -> bool {
	named, is_named := type.variant.(Named)
	return is_named && named.symbol == symbol
}

@(private = "file")
resolve_variable :: proc(c: ^Program, symbol: ^Symbol, node: ^ast.Value_Decl) {
	if node.type != nil {
		symbol.type = resolve_type(c, symbol.scope, node.type, node.values[symbol.index] if symbol.index < len(node.values) else nil)
		return
	}
	operand := unpacked_value(c, symbol.scope, node.values, symbol.index, len(node.names))
	symbol.type = default_type(operand.type) if operand.mode != .Type else nil
	if operand.symbol != nil && operand.symbol.kind == .Group {
		symbol.type = nil
	}
}

@(private)
is_type_declaration :: proc(expression: ^ast.Expr) -> bool {
	#partial switch node in unwrapped(expression).derived {
	case ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Bit_Field_Type, ^ast.Distinct_Type, ^ast.Proc_Type:
		return true
	}
	return false
}

@(private)
unwrapped :: proc(expression: ^ast.Expr) -> ^ast.Expr {
	current := expression
	for current != nil {
		#partial switch node in current.derived {
		case ^ast.Paren_Expr:
			if node.expr == nil {
				return current
			}
			current = node.expr
			continue
		case ^ast.Helper_Type:
			if node.type == nil {
				return current
			}
			current = node.type
			continue
		}
		break
	}
	return current
}

@(private = "file")
resolve_constant :: proc(c: ^Program, symbol: ^Symbol, node: ^ast.Value_Decl) {
	if symbol.index >= len(node.values) {
		symbol.type = resolve_type(c, symbol.scope, node.type) if node.type != nil else nil
		return
	}
	expression := node.values[symbol.index]
	if is_type_declaration(expression) {
		symbol.kind = .Type
		if symbol.type == nil {
			symbol.type = create_type(c, Named{symbol = symbol, origin = symbol})
		}
		named := &symbol.type.variant.(Named)
		scope := symbol.scope
		if parameters := record_parameters(expression); parameters != nil {
			scope = record_scope(c, symbol.scope, expression, parameters)
			symbol.generic = symbol
			symbol.flags += {.Polymorphic}
		}
		base := resolve_type(c, scope, expression)
		named = &symbol.type.variant.(Named)
		named.base = base_type(base)
		if enumeration, is_enum := unwrapped(expression).derived.(^ast.Enum_Type); is_enum && base != nil {
			_ = enumeration
			for value in base.variant.(Enum).values {
				value.type = symbol.type
			}
		}
		return
	}

	#partial switch value in ast.unparen_expr(expression).derived {
	case ^ast.Proc_Lit:
		symbol.kind = .Procedure
		symbol.type = resolve_procedure_type(c, symbol.scope, value.type, symbol)
		record(c, symbol.scope, expression, {mode = .Value, type = symbol.type, symbol = symbol}, nil)
		return
	case ^ast.Proc_Group:
		symbol.kind = .Group
		return
	case ^ast.Asm_Template:
		symbol.kind = .Procedure
		symbol.type = resolve_procedure_type(c, symbol.scope, value.type, symbol)
		return
	}

	declared := resolve_type(c, symbol.scope, node.type) if node.type != nil else nil
	operand := check_value(c, symbol.scope, expression, declared)
	symbol.type = operand.type
	symbol.alias = operand.symbol
	#partial switch operand.mode {
	case .Type:
		symbol.kind = .Type
		if operand.symbol != nil {
			symbol.generic = operand.symbol.generic
		}
		if symbol.generic == nil {
			symbol.type = aliased(c, operand.type, symbol)
		}
	case .Builtin:
		symbol.kind = .Builtin
		symbol.builtin = operand.symbol.builtin
	case .Group:
		symbol.kind = .Group
	case .Import:
		symbol.kind = operand.symbol.kind
		symbol.imported = operand.symbol.imported
	case .Value:
		if operand.symbol != nil && operand.symbol.kind == .Procedure {
			symbol.kind = .Procedure
		} else if _, is_literal := ast.unparen_expr(expression).derived.(^ast.Comp_Lit); is_literal {
			symbol.value = new_clone(Compound{expression, symbol.scope}, c.owner.allocator)
		}
	case .Constant:
		symbol.value = operand.value
		if declared != nil {
			symbol.type = declared
			symbol.value = convert_constant(c, operand.value, declared)
		}
	}
	if symbol.kind == .Constant {
		if declared != nil {
			symbol.type = declared
		}
		symbol.alias = nil
	}
}

@(private = "file")
resolve_field :: proc(c: ^Program, symbol: ^Symbol, node: ^ast.Field) {
	if node.type == nil {
		operand := check_value(c, symbol.scope, node.default_value)
		symbol.type = default_type(operand.type)
		if .Polymorphic in symbol.flags {
			symbol.kind = .Constant
		}
		return
	}
	if .Variadic in symbol.flags {
		element := resolve_type(c, symbol.scope, node.type.derived.(^ast.Ellipsis).expr)
		symbol.type = slice_of(c, element)
		return
	}
	type := resolve_type(c, symbol.scope, node.type)
	if .Polymorphic in symbol.flags && is_basic(type, .Typeid) {
		symbol.kind = .Type
		specialization: ^Type
		if typeid_node, is_typeid := node.type.derived.(^ast.Typeid_Type); is_typeid && typeid_node.specialization != nil {
			specialization = resolve_type(c, symbol.scope, typeid_node.specialization)
		}
		symbol.type = create_type(c, Generic{name = symbol.name, symbol = symbol, specialization = specialization})
		return
	}
	if .Polymorphic in symbol.flags {
		symbol.kind = .Constant
	}
	symbol.type = type
}
