package parameters

import "../../refactor"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

@(private)
Parameter :: struct {
	name:        string,
	ident:       ^ast.Expr,
	field:       ^ast.Field,
	field_at:    int,
	name_at:     int,
	is_variadic: bool,
}

@(private)
Procedure :: struct {
	declaration: ^ast.Value_Decl,
	literal:     ^ast.Proc_Lit,
	name:        ^ast.Ident,
	parameters:  []Parameter,
}

@(private = "file", rodata)
FIXING_ATTRIBUTES := []string{
	"deferred_in",
	"deferred_in_by_ptr",
	"deferred_in_out",
	"deferred_in_out_by_ptr",
	"deferred_none",
	"deferred_out",
	"deferred_out_by_ptr",
	"export",
	"fini",
	"init",
	"instrumentation_enter",
	"instrumentation_exit",
	"link_name",
	"linkage",
	"test",
}

@(private)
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

@(private)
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

@(private)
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

@(private)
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
	for attribute in procedure.declaration.attributes {
		for element in attribute.elems {
			key := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				key = pair.field
			}
			ident := identifier_of(key)
			if ident == nil {
				continue
			}
			is_fixing := strings.has_prefix(ident.name, "objc_")
			for fixing in FIXING_ATTRIBUTES {
				is_fixing ||= ident.name == fixing
			}
			if is_fixing {
				return fmt.aprintf("'%s' has the attribute '%s', which fixes how it is called", name, ident.name)
			}
		}
	}
	return nil
}

@(private)
field_span :: proc(code: string, field: ^ast.Field) -> Span {
	start, end := syntax.extent_of(field)
	for {
		before := strings.trim_right(code[:start], " \t")
		word := len(before)
		for word > 0 && (is_word(before[word - 1])) {
			word -= 1
		}
		is_keyword := before[word:] == "using"
		is_directive := word > 0 && word < len(before) && before[word - 1] == '#'
		if !is_keyword && !is_directive {
			return {start, end}
		}
		start = word - 1 if is_directive else word
	}
}

@(private = "file")
is_word :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
		return true
	}
	return false
}

@(private)
signature_list :: proc(code: string, literal: ^ast.Proc_Lit) -> List {
	list := literal.type.params
	spans := make([]Span, len(list.list))
	for field, i in list.list {
		spans[i] = field_span(code, field)
	}
	return {code, opening_parenthesis(code, literal.type.pos.offset), list.end.offset, spans}
}

@(private)
opening_parenthesis :: proc(code: string, from: int) -> int {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code[from:], "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	for {
		#partial switch token := tokenizer.scan(&scanner); token.kind {
		case .Open_Paren:
			return from + token.pos.offset
		case .EOF:
			return from
		}
	}
}
