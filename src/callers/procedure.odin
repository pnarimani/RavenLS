package callers

import "../refactor"
import "../syntax"
import "core:fmt"
import "core:odin/ast"

Parameter :: struct {
	name:        string,
	ident:       ^ast.Expr,
	field:       ^ast.Field,
	field_at:    int,
	name_at:     int,
	is_variadic: bool,
}

Procedure :: struct {
	declaration: ^ast.Value_Decl,
	literal:     ^ast.Proc_Lit,
	name:        ^ast.Ident,
	parameters:  []Parameter,
}

identifier_of :: proc(expression: ^ast.Node) -> ^ast.Ident {
	if expression == nil {
		return nil
	}
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return node
	case ^ast.Poly_Type:
		return node.type
	}
	return nil
}

procedure_at :: proc(path: []^ast.Node, literal_at: int) -> (procedure: Procedure, at: int, ok: bool) {
	literal := path[literal_at].derived.(^ast.Proc_Lit) or_return
	at = literal_at - 1
	for at >= 0 {
		if _, is_paren := path[at].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		at -= 1
	}
	if at < 0 {
		return
	}
	declaration := path[at].derived.(^ast.Value_Decl) or_return
	for value, i in declaration.values {
		if ast.unparen_expr(value) != literal || i >= len(declaration.names) {
			continue
		}
		name := declaration.names[i].derived.(^ast.Ident) or_return
		return {declaration, literal, name, parameters_of(literal)}, at, true
	}
	return
}

parameters_of :: proc(literal: ^ast.Proc_Lit) -> []Parameter {
	found := make([dynamic]Parameter)
	if literal.type == nil || literal.type.params == nil {
		return nil
	}
	for field, i in literal.type.params.list {
		is_variadic := false
		if field.type != nil {
			_, is_variadic = field.type.derived.(^ast.Ellipsis)
		}
		if len(field.names) == 0 {
			append(&found, Parameter{field = field, field_at = i, is_variadic = is_variadic})
		}
		for expression, j in field.names {
			ident := identifier_of(expression)
			name := ident.name if ident != nil else ""
			append(&found, Parameter{name, expression, field, i, j, is_variadic})
		}
	}
	return found[:]
}

declaration_problem :: proc(procedure: Procedure, path: []^ast.Node) -> refactor.Reason {
	name := procedure.name.name
	switch {
	case procedure.declaration.is_mutable:
		return fmt.aprintf("'%s' is a variable, so its type is used", name)
	case procedure.declaration.type != nil:
		return fmt.aprintf("the type of '%s' is written at its declaration", name)
	case procedure.literal.body == nil:
		return fmt.aprintf("'%s' is a foreign procedure", name)
	case name == "main":
		return "the program starts in 'main'"
	}
	for node in path {
		if _, is_foreign := node.derived.(^ast.Foreign_Block_Decl); is_foreign {
			return fmt.aprintf("'%s' is in a foreign block", name)
		}
	}
	if attribute, is_fixing := syntax.fixing_attribute(procedure.declaration); is_fixing {
		return fmt.aprintf("'%s' has the attribute '%s', which fixes how it is called", name, attribute)
	}
	return nil
}
