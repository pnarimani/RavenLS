package sema

import "../syntax"
import "core:odin/ast"

Name_Role :: enum u8 {
	Use,
	Member,
	Key,
	Probe,
	Declaration,
	Label,
	Unclear,
}

Written_Name :: struct {
	using exposure: Exposure,
	symbol:         ^Symbol,
	role:           Name_Role,
	is_exposed:     bool,
	is_hidden:      bool,
	is_active:      bool,
}

names_of_declaration :: proc(session: ^Session, file: ^syntax.File, declaration: ^ast.Node, allocator := context.allocator) -> (names: []Written_Name, ok: bool) {
	place := visit_range(session, file, declaration.pos.offset, declaration.end.offset) or_return

	Search :: struct {
		place: ^Place,
		path:  [dynamic]^ast.Node,
		seen:  map[int]struct {},
		found: [dynamic]Written_Name,
	}
	search := Search {
		place = &place,
		path  = make([dynamic]^ast.Node, context.temp_allocator),
		seen  = make(map[int]struct {}, context.temp_allocator),
		found = make([dynamic]Written_Name, allocator),
	}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				pop(&search.path)
				return nil
			}
			append(&search.path, node)
			ident, is_ident := node.derived.(^ast.Ident)
			if is_ident && ident.name != "" && ident.name != "_" && ident.pos.offset not_in search.seen {
				search.seen[ident.pos.offset] = {}
				append(&search.found, describe_name(search.place.v.c, search.place.file, search.path[:], ident, search.found.allocator))
			}
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, file, declaration, bodies_of(place.file.package_))
	return search.found[:], !place.v.c.is_aborted
}

@(private = "file")
describe_name :: proc(c: ^Program, file: ^Package_File, path: []^ast.Node, ident: ^ast.Ident, allocator := context.allocator) -> (name: Written_Name) {
	name.name = ident
	name.role = role_of(file, path)
	name.symbol = symbol_of_node(c, file, ident)
	name.is_active = true
	switch name.role {
	case .Member, .Key, .Declaration, .Label:
		return
	case .Use, .Probe, .Unclear:
	}
	if name.symbol == nil {
		name.is_active = is_compiled(c, file, path)
		if !name.is_active && is_declared_on_the_way(path[:len(path) - 1], ident.name) {
			return
		}
	}
	scope := scope_of_path(file, path)
	if name.symbol == nil {
		name.symbol = find_name(c, scope, ident.name, ident.pos.offset)
	}
	if exposure, is_exposed := exposure_of(c, scope, ident, allocator); is_exposed {
		name.exposure = exposure
		name.is_exposed = true
		name.is_hidden = is_root_hidden(c, file, scope, exposure)
	}
	return
}

@(private)
role_of :: proc(file: ^Package_File, path: []^ast.Node) -> Name_Role {
	if len(path) < 2 {
		return .Unclear
	}
	child, parent := path[len(path) - 1], path[len(path) - 2]
	above := path[len(path) - 3] if len(path) > 2 else nil
	#partial switch node in parent.derived {
	case ^ast.Selector_Expr:
		return .Member if node.field == child else .Use
	case ^ast.Implicit_Selector_Expr:
		return .Member
	case ^ast.Attribute:
		return .Key
	case ^ast.Field_Value:
		return role_of_key(file, above) if node.field == child else .Use
	case ^ast.Call_Expr:
		return role_of_argument(node, child)
	case ^ast.Value_Decl:
		return .Declaration if is_among(node.names, child) else .Use
	case ^ast.Field:
		return .Declaration if is_among(node.names, child) else .Use
	case ^ast.Bit_Field_Field:
		return .Declaration if node.name == child else .Use
	case ^ast.Enum_Type:
		return .Declaration if is_among(node.fields, child) else .Use
	case ^ast.Poly_Type:
		return .Declaration if node.type == child else .Use
	case ^ast.Range_Stmt:
		return .Declaration if is_among(node.vals, child) else .Label if node.label == child else .Use
	case ^ast.Unroll_Range_Stmt:
		return .Declaration if node.val0 == child || node.val1 == child else .Label if node.label == child else .Use
	case ^ast.Assign_Stmt:
		return .Declaration if node.op.kind == .In && is_among(node.lhs, child) else .Use
	case ^ast.Unary_Expr:
		if node.op.kind == .And && above != nil {
			if loop, is_loop := above.derived.(^ast.Range_Stmt); is_loop && is_among(loop.vals, parent) {
				return .Declaration
			}
			if tag, is_tag := above.derived.(^ast.Assign_Stmt); is_tag && tag.op.kind == .In && is_among(tag.lhs, parent) {
				return .Declaration
			}
		}
	case ^ast.Branch_Stmt:
		return .Label
	case ^ast.Or_Branch_Expr:
		return .Label if node.label == child else .Use
	case ^ast.Block_Stmt:
		return .Label if node.label == child else .Use
	case ^ast.If_Stmt:
		return .Label if node.label == child else .Use
	case ^ast.For_Stmt:
		return .Label if node.label == child else .Use
	case ^ast.Switch_Stmt:
		return .Label if node.label == child else .Use
	case ^ast.Type_Switch_Stmt:
		return .Label if node.label == child else .Use
	}
	return .Use
}

@(private = "file")
role_of_key :: proc(file: ^Package_File, owner: ^ast.Node) -> Name_Role {
	if owner == nil {
		return .Unclear
	}
	#partial switch node in owner.derived {
	case ^ast.Enum_Type:
		return .Declaration
	case ^ast.Call_Expr, ^ast.Attribute, ^ast.Return_Stmt:
		return .Key
	case ^ast.Comp_Lit:
		finding := file.package_.memo[node]
		return role_of_key_in(finding.type) if finding != nil else .Unclear
	}
	return .Unclear
}

@(private = "file")
role_of_key_in :: proc(type: ^Type) -> Name_Role {
	base := base_type(type)
	if base == nil {
		return .Unclear
	}
	#partial switch variant in base.variant {
	case Struct, Bit_Field, Basic:
		return .Key
	case Map, Array, Enumerated_Array, Slice, Dynamic_Array, Fixed_Dynamic_Array, Soa:
		return .Use
	}
	return .Unclear
}

@(private = "file")
role_of_argument :: proc(call: ^ast.Call_Expr, argument: ^ast.Node) -> Name_Role {
	if len(call.args) == 0 || call.expr == argument {
		return .Use
	}
	#partial switch callee in call.expr.derived {
	case ^ast.Basic_Directive:
		switch callee.name {
		case "defined":
			return .Probe
		case "config", "caller_expression":
			return .Key if call.args[0] == argument else .Use
		}
	case ^ast.Ident:
		is_field := callee.name == "offset_of" || callee.name == "offset_of_member"
		return .Member if is_field && len(call.args) == 2 && call.args[1] == argument else .Use
	}
	return .Use
}

is_compiled_at :: proc(session: ^Session, file: ^syntax.File, offset: int) -> bool {
	c, in_program, path, ok := visited_path(session, file, offset)
	return ok && in_program.is_built && is_compiled(c, in_program, path)
}

@(private = "file")
is_compiled :: proc(c: ^Program, file: ^Package_File, path: []^ast.Node) -> bool {
	for node, i in path {
		choice := node.derived.(^ast.When_Stmt) or_continue
		if i + 1 >= len(path) || path[i + 1] == choice.cond {
			continue
		}
		body := active_branch(c, scope_of_path(file, path[:i + 1]), choice)
		is_taken := false
		for inner in path[i + 1:] {
			is_taken ||= body != nil && inner == body
		}
		if !is_taken {
			return false
		}
	}
	return true
}

@(private = "file")
is_declared_on_the_way :: proc(path: []^ast.Node, name: string) -> bool {
	for node in path {
		#partial switch inner in node.derived {
		case ^ast.Block_Stmt:
			if declares(inner.stmts, name) {
				return true
			}
		case ^ast.Case_Clause:
			if declares(inner.body, name) {
				return true
			}
		case ^ast.If_Stmt:
			if declares({inner.init}, name) {
				return true
			}
		case ^ast.For_Stmt:
			if declares({inner.init}, name) {
				return true
			}
		case ^ast.Switch_Stmt:
			if declares({inner.init}, name) {
				return true
			}
		case ^ast.Range_Stmt:
			if names_any(inner.vals, name) {
				return true
			}
		case ^ast.Unroll_Range_Stmt:
			if names_any({inner.val0, inner.val1}, name) {
				return true
			}
		case ^ast.Type_Switch_Stmt:
			if tag, is_tag := node_as(inner.tag, ^ast.Assign_Stmt); is_tag && names_any(tag.lhs, name) {
				return true
			}
		case ^ast.Proc_Lit:
			if inner.type != nil && (has_field(inner.type.params, name) || has_field(inner.type.results, name)) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
declares :: proc(statements: []^ast.Stmt, name: string) -> bool {
	for statement in statements {
		if declaration, is_declaration := node_as(statement, ^ast.Value_Decl); is_declaration && names_any(declaration.names, name) {
			return true
		}
	}
	return false
}

@(private = "file")
has_field :: proc(fields: ^ast.Field_List, name: string) -> bool {
	if fields == nil {
		return false
	}
	for field in fields.list {
		if names_any(field.names, name) {
			return true
		}
	}
	return false
}

@(private = "file")
names_any :: proc(expressions: []^ast.Expr, name: string) -> bool {
	for expression in expressions {
		if ident, is_ident := ident_of(expression); is_ident && ident.name == name {
			return true
		}
	}
	return false
}

@(private = "file")
is_among :: proc(expressions: []^ast.Expr, node: ^ast.Node) -> bool {
	for expression in expressions {
		if expression == node {
			return true
		}
	}
	return false
}
