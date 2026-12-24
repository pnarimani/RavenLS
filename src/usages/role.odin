package usages

import "../sema"
import "core:odin/ast"

Role :: enum u8 {
	Read,
	Write,
	Read_Write,
	Address,
	Place,
	Call,
	Type,
	Declaration,
	Qualifier,
	Import,
	Argument_Name,
	Field_Name,
	Group_Member,
	Attribute,
	Label,
	Package_Clause,
}

NOT_AN_ARGUMENT :: -1

@(private)
classify :: proc(usage: ^Usage) {
	usage.argument = NOT_AN_ARGUMENT
	if len(usage.path) == 0 {
		return
	}
	if _, is_import := usage.path[len(usage.path) - 1].derived.(^ast.Import_Decl); is_import {
		usage.role = .Declaration
		return
	}
	find_call(usage)
	usage.role = role_in_expression(usage)
	switch {
	case sema.is_target(usage.session, usage.written, {usage.file.path, usage.start}):
		usage.role = .Declaration
	case usage.symbol != nil && usage.symbol.kind == .Type && usage.role != .Argument_Name && usage.role != .Attribute:
		usage.role = .Type
	}
}

@(private = "file")
find_call :: proc(usage: ^Usage) {
	node := usage.path[len(usage.path) - 1]
	#reverse for parent in usage.path[:len(usage.path) - 1] {
		#partial switch holder in parent.derived {
		case ^ast.Call_Expr:
			usage.call = holder
			for argument, at in holder.args {
				if argument == node {
					usage.argument = at
				}
			}
			return
		case ^ast.Selector_Call_Expr:
			usage.call = holder.call
			return
		case ^ast.Proc_Lit, ^ast.Block_Stmt, ^ast.Value_Decl:
			return
		}
		node = parent
	}
}

@(private = "file")
role_in_expression :: proc(usage: ^Usage) -> Role {
	node := usage.path[len(usage.path) - 1]
	for i := len(usage.path) - 2; i >= 0; i -= 1 {
		#partial switch parent in usage.path[i].derived {
		case ^ast.Paren_Expr, ^ast.Implicit_Selector_Expr:
		case ^ast.Selector_Expr:
			if parent.expr == node {
				if usage.symbol != nil && usage.symbol.kind == .Import {
					return .Qualifier
				}
				if !holds_its_parts(usage, node) {
					return .Read
				}
				usage.is_partial = true
			}
		case ^ast.Index_Expr:
			if parent.expr != node || !holds_its_parts(usage, node) {
				return .Read
			}
			usage.is_partial = true
		case ^ast.Matrix_Index_Expr:
			if parent.expr != node {
				return .Read
			}
			usage.is_partial = true
		case ^ast.Slice_Expr:
			return .Place if parent.expr == node && holds_its_parts(usage, node) else .Read
		case ^ast.Unary_Expr:
			return .Address if parent.op.kind == .And else .Read
		case ^ast.Assign_Stmt:
			return role_in_assignment(usage, parent, node, usage.path[i - 1] if i > 0 else nil)
		case ^ast.Range_Stmt:
			return .Place if parent.expr == node && is_any_by_reference(parent.vals) else .Read
		case ^ast.Call_Expr:
			return .Call if parent.expr == node else .Read
		case ^ast.Selector_Call_Expr:
			return .Place if usage.is_partial else .Call
		case ^ast.Field_Value:
			if parent.field == node {
				return role_of_key(usage, i)
			}
		case ^ast.Attribute:
			return .Attribute
		case ^ast.Proc_Group:
			return .Group_Member
		case ^ast.Branch_Stmt:
			return .Label
		case ^ast.Or_Branch_Expr:
			if parent.label == node {
				return .Label
			}
			return .Read
		case:
			return .Read
		}
		node = usage.path[i]
	}
	return .Read
}

@(private = "file")
role_in_assignment :: proc(usage: ^Usage, assignment: ^ast.Assign_Stmt, node, outer: ^ast.Node) -> Role {
	if len(assignment.rhs) == 0 {
		return .Read
	}
	for target in assignment.lhs {
		if target == node {
			return .Write if assignment.op.kind == .Eq else .Read_Write
		}
	}
	if outer != nil {
		if _, is_type_switch := outer.derived.(^ast.Type_Switch_Stmt); is_type_switch && is_any_by_reference(assignment.lhs) {
			return .Place
		}
	}
	return .Read
}

@(private = "file")
is_any_by_reference :: proc(names: []^ast.Expr) -> bool {
	for name in names {
		if name == nil {
			continue
		}
		if reference, is_unary := name.derived.(^ast.Unary_Expr); is_unary && reference.op.kind == .And {
			return true
		}
	}
	return false
}

@(private = "file")
role_of_key :: proc(usage: ^Usage, at: int) -> Role {
	if at == 0 {
		return .Read
	}
	#partial switch holder in usage.path[at - 1].derived {
	case ^ast.Call_Expr:
		return .Argument_Name
	case ^ast.Comp_Lit:
		if usage.symbol != nil && usage.symbol.kind == .Field {
			return .Field_Name
		}
	}
	return .Read
}

@(private = "file")
holds_its_parts :: proc(usage: ^Usage, node: ^ast.Node) -> bool {
	type := sema.type_of_expression(usage.session, usage.file, node)
	return type != nil && sema.holds_its_parts(type)
}
