package refactor

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:os"
import "core:strings"

value_of_argument :: proc(argument: ^ast.Expr) -> ^ast.Expr {
	pair, is_pair := argument.derived.(^ast.Field_Value)
	return pair.value if is_pair else argument
}

@(private)
argument_place :: proc(site: Site, call: ^ast.Call_Expr, at: int) -> Place {
	node := site.path[at]
	if cast(^ast.Node)call.expr == node {
		return {}
	}
	callee := ast.unparen_expr(call.expr)
	operand, is_known := sema.operand_of_expression(site.session, site.file, callee)
	if is_known && operand.mode == .Type {
		return {type = type_of_part(site, call), is_converted = true}
	}
	if is_pure(site.session, site.file, call) {
		for argument in call.args {
			other := value_of_argument(argument)
			if cast(^ast.Node)other != node {
				if type, is_typed := typed(site, other); is_typed {
					return {type = type}
				}
			}
		}
		if is_computed_from_arguments(site.session, site.file, call) {
			return place_at(site, at - 1)
		}
		return {type = expected(site, node), is_chosen = true}
	}
	signature := sema.base_type(operand.type)
	if signature != nil {
		if procedure, is_procedure := signature.variant.(sema.Procedure); is_procedure && procedure.node != nil {
			field, name := parameter_of(&procedure, call, node)
			if field != nil {
				if fixed := sibling_type(site, &procedure, call, field); fixed != nil {
					return {type = fixed}
				}
				is_grouped := sema.group_of_call(site.session, site.file, call) != nil && !is_declared_in(site.session, site.file, call.expr, {"base:runtime"})
				is_chosen := is_grouped || is_open_parameter(field, name)
				return {type = expected(site, node), is_chosen = is_chosen}
			}
		}
	}
	return {type = expected(site, node), is_chosen = sema.group_of_call(site.session, site.file, call) != nil}
}

@(private = "file")
parameter_of :: proc(procedure: ^sema.Procedure, call: ^ast.Call_Expr, argument: ^ast.Node) -> (field: ^ast.Field, name: ^ast.Expr) {
	signature := procedure.node
	if signature.params == nil {
		return
	}
	named := ""
	position := -1
	for given, i in call.args {
		if pair, is_pair := given.derived.(^ast.Field_Value); is_pair {
			if cast(^ast.Node)pair == argument || cast(^ast.Node)pair.value == argument {
				ident := pair.field.derived.(^ast.Ident) or_else nil
				if ident == nil {
					return
				}
				named = ident.name
				break
			}
		} else if cast(^ast.Node)given == argument {
			position = i
			break
		}
	}
	if selector, is_selector := call.expr.derived.(^ast.Selector_Expr); is_selector && selector.op.kind == .Arrow_Right && position >= 0 {
		position += 1
	}
	index := sema.parameter_position(procedure, named, position)
	for listed in signature.params.list {
		if index >= 0 && index < len(listed.names) {
			return listed, listed.names[index]
		}
		index -= len(listed.names)
	}
	return
}

@(private = "file")
is_open_parameter :: proc(field: ^ast.Field, name: ^ast.Expr) -> bool {
	if name != nil {
		if _, is_constant_parameter := name.derived.(^ast.Poly_Type); is_constant_parameter {
			return true
		}
	}
	if field.type == nil {
		return false
	}
	is_generic := false
	visitor := ast.Visitor {
		data = &is_generic,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if _, is_poly := node.derived.(^ast.Poly_Type); is_poly {
				(^bool)(visitor.data)^ = true
				return nil
			}
			return visitor
		},
	}
	ast.walk(&visitor, field.type)
	return is_generic
}

@(private = "file")
sibling_type :: proc(site: Site, procedure: ^sema.Procedure, call: ^ast.Call_Expr, field: ^ast.Field) -> ^sema.Type {
	if field.type == nil {
		return nil
	}
	poly, is_poly := field.type.derived.(^ast.Poly_Type)
	if !is_poly || poly.type == nil {
		return nil
	}
	for argument in call.args {
		other := value_of_argument(argument)
		listed, _ := parameter_of(procedure, call, other)
		if listed == nil || listed == field || listed.type == nil {
			continue
		}
		if ident, is_ident := listed.type.derived.(^ast.Ident); is_ident && ident.name == poly.type.name {
			if type, is_typed := typed(site, other); is_typed {
				return type
			}
		}
	}
	return nil
}

receives_code :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node) -> (callee: string, ok: bool) {
	for i := len(path) - 1; i > 0; i -= 1 {
		call := path[i - 1].derived.(^ast.Call_Expr) or_continue
		if cast(^ast.Node)call.expr == path[i] {
			continue
		}
		signature := sema.base_type(sema.type_of_expression(session, file, ast.unparen_expr(call.expr)))
		if signature == nil {
			continue
		}
		procedure := signature.variant.(sema.Procedure) or_continue
		if takes_code(procedure.node) && !is_declared_in(session, file, call.expr, {"base:runtime", "core:log", "core:testing"}) {
			return syntax.source_of(file, call.expr), true
		}
	}
	return
}

@(private = "file")
takes_code :: proc(signature: ^ast.Proc_Type) -> bool {
	if signature == nil || signature.params == nil {
		return false
	}
	for field in signature.params.list {
		value := field.default_value
		if value == nil {
			continue
		}
		if call, is_call := value.derived.(^ast.Call_Expr); is_call {
			value = call.expr
		}
		if directive, is_directive := value.derived.(^ast.Basic_Directive); is_directive && directive.name == "caller_expression" {
			return true
		}
	}
	return false
}

@(private)
is_declared_in :: proc(session: ^sema.Session, file: ^syntax.File, callee: ^ast.Expr, import_paths: []string) -> bool {
	ident := ast.unparen_expr(callee)
	if selector, is_selector := ident.derived.(^ast.Selector_Expr); is_selector {
		ident = selector.field
	}
	operand, ok := sema.operand_of_expression(session, file, ident)
	if !ok || operand.symbol == nil || operand.symbol.package_ == nil {
		return false
	}
	directory := operand.symbol.package_.directory
	for import_path in import_paths {
		collection, _, folder := strings.partition(import_path, ":")
		root := sema.collection_folder(session, collection)
		if root != "" && strings.has_prefix(directory, root) {
			if rest := directory[len(root):]; len(rest) > 0 && os.is_path_separator(rest[0]) {
				inside, _ := strings.replace_all(rest[1:], `\`, "/", context.temp_allocator)
				if inside == folder {
					return true
				}
			}
		}
	}
	return false
}
