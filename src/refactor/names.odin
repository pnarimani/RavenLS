package refactor

import "../index"
import "../request"
import "../sema"
import "../workspace"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

@(private = "file")
MAX_TRIES :: 100

@(private = "file", rodata)
VERBS := []string{"get_", "make_", "new_", "create_", "alloc_", "find_", "load_", "read_", "compute_", "calculate_", "calc_", "build_", "parse_", "to_", "from_"}

suggest_name :: proc(found: ^Scan, expression: ^ast.Expr) -> string {
	name := name_from(found, expression, 0)
	return name if name != "" && name != "_" else "value"
}

@(private = "file")
name_from :: proc(found: ^Scan, expression: ^ast.Expr, depth: int) -> string {
	if expression == nil || depth > 4 {
		return ""
	}
	next := depth + 1
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return snake_case(node.name)
	case ^ast.Selector_Expr:
		return snake_case(node.field.name) if node.field != nil else ""
	case ^ast.Implicit_Selector_Expr:
		return snake_case(node.field.name)
	case ^ast.Selector_Call_Expr:
		return name_from(found, node.call.expr, next)
	case ^ast.Paren_Expr:
		return name_from(found, node.expr, next)
	case ^ast.Unary_Expr:
		return name_from(found, node.expr, next)
	case ^ast.Deref_Expr:
		return name_from(found, node.expr, next)
	case ^ast.Auto_Cast:
		return name_from(found, node.expr, next)
	case ^ast.Type_Cast:
		return name_from(found, node.expr, next)
	case ^ast.Or_Return_Expr:
		return name_from(found, node.expr, next)
	case ^ast.Or_Branch_Expr:
		return name_from(found, node.expr, next)
	case ^ast.Or_Else_Expr:
		return name_from(found, node.x, next)
	case ^ast.Ternary_If_Expr:
		return name_from(found, node.x, next)
	case ^ast.Ternary_When_Expr:
		return name_from(found, node.x, next)
	case ^ast.Type_Assertion:
		return name_of_type(found, node.type)
	case ^ast.Comp_Lit:
		return name_of_type(found, node.type)
	case ^ast.Index_Expr:
		base := name_from(found, node.expr, next)
		if single := singular(base); single != "" {
			return single
		}
		return "element" if base == "" else strings.concatenate({base, "_item"})
	case ^ast.Slice_Expr:
		return name_from(found, node.expr, next)
	case ^ast.Basic_Lit:
		if node.tok.kind == .String {
			return "text"
		}
	case ^ast.Binary_Expr:
		#partial switch node.op.kind {
		case .Add:
			return "sum"
		case .Sub:
			return "difference"
		case .Mul:
			return "product"
		case .Quo:
			return "quotient"
		case .Cmp_And, .Cmp_Or, .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq, .In, .Not_In:
			return "condition"
		}
	case ^ast.Call_Expr:
		return name_of_call(found, node, next)
	}
	return ""
}

@(private = "file")
name_of_call :: proc(found: ^Scan, call: ^ast.Call_Expr, depth: int) -> string {
	callee := ast.unparen_expr(call.expr)
	if selector, is_selector := callee.derived.(^ast.Selector_Expr); is_selector && selector.field != nil {
		callee = selector.field
	}
	ident, is_ident := callee.derived.(^ast.Ident)
	if !is_ident {
		return ""
	}
	name := name_at(found, ident.pos.offset)
	if name != nil && name.written != nil {
		#partial switch name.written.kind {
		case .Type:
			if len(call.args) == 1 {
				return name_from(found, call.args[0], depth)
			}
		case .Builtin:
			#partial switch name.written.builtin {
			case .Len:
				return "count"
			case .Cap:
				return "capacity"
			case .Size_Of:
				return "size"
			case .Min:
				return "smallest"
			case .Max:
				return "largest"
			}
			if len(call.args) > 0 {
				if ident.name == "new" || ident.name == "make" {
					return name_of_type(found, call.args[0]) if ident.name == "new" else "items"
				}
				return name_from(found, call.args[0], depth)
			}
		}
	}
	if ident.name == "make" {
		return "items"
	}
	if ident.name == "new" && len(call.args) > 0 {
		return name_of_type(found, call.args[0])
	}
	for verb in VERBS {
		if len(ident.name) > len(verb) && strings.has_prefix(ident.name, verb) {
			return snake_case(ident.name[len(verb):])
		}
	}
	return snake_case(ident.name)
}

@(private = "file")
name_of_type :: proc(found: ^Scan, type: ^ast.Expr) -> string {
	if type == nil {
		return ""
	}
	#partial switch node in type.derived {
	case ^ast.Ident:
		switch node.name {
		case "int", "i8", "i16", "i32", "i64", "uint", "u8", "u16", "u32", "u64", "f16", "f32", "f64", "bool", "string", "rune", "rawptr", "any":
			return ""
		}
		return snake_case(node.name)
	case ^ast.Selector_Expr:
		return snake_case(node.field.name)
	case ^ast.Call_Expr:
		return name_of_type(found, node.expr)
	case ^ast.Pointer_Type:
		return name_of_type(found, node.elem)
	}
	return ""
}

snake_case :: proc(name: string) -> string {
	b := strings.builder_make()
	for i in 0 ..< len(name) {
		character := name[i]
		switch character {
		case 'A' ..= 'Z':
			previous: byte = name[i - 1] if i > 0 else '_'
			is_after_word := previous >= 'a' && previous <= 'z' || previous >= '0' && previous <= '9'
			ends_acronym := previous >= 'A' && previous <= 'Z' && i + 1 < len(name) && name[i + 1] >= 'a' && name[i + 1] <= 'z'
			if is_after_word || ends_acronym {
				strings.write_byte(&b, '_')
			}
			strings.write_byte(&b, character + 'a' - 'A')
		case:
			strings.write_byte(&b, character)
		}
	}
	return strings.to_string(b)
}

@(private = "file")
singular :: proc(name: string) -> string {
	switch {
	case strings.has_suffix(name, "ies") && len(name) > 3:
		return strings.concatenate({name[:len(name) - 3], "y"})
	case strings.has_suffix(name, "sses"), strings.has_suffix(name, "ches"), strings.has_suffix(name, "shes"), strings.has_suffix(name, "xes"):
		return name[:len(name) - 2]
	case strings.has_suffix(name, "s") && !strings.has_suffix(name, "ss") && len(name) > 1:
		return name[:len(name) - 1]
	}
	return ""
}

free_name :: proc(ctx: ^request.Context, found: ^Scan, at: int, base: string) -> string {
	return free_name_in(ctx, {{found, at}}, base)
}

Scope :: struct {
	found: ^Scan,
	at:    int,
}

free_name_in :: proc(ctx: ^request.Context, scopes: []Scope, base: string) -> string {
	declared: []index.Declaration
	if ctx.view.index != nil {
		declared = index.declarations_in_package(ctx.view.index, workspace.directory_of(scopes[0].found.file.path), context.temp_allocator)
	}
	next: for i in 1 ..= MAX_TRIES {
		name := base
		if i > 1 {
			buffer := strings.builder_make()
			strings.write_string(&buffer, base)
			strings.write_int(&buffer, i)
			name = strings.to_string(buffer)
		}
		for scope in scopes {
			if !is_name_free(scope.found, scope.at, name, declared) {
				continue next
			}
		}
		return name
	}
	return ""
}

@(private = "file")
is_name_free :: proc(found: ^Scan, at: int, name: string, declared: []index.Declaration) -> bool {
	if !is_identifier(name) {
		return false
	}
	for &used in found.names {
		if !is_member(&used) && found.file.text[used.start:used.end] == name {
			return false
		}
	}
	for declaration in declared {
		if declaration.name == name {
			return false
		}
	}
	if _, is_declared := sema.declaration_in_file(found.session, found.file, name); is_declared {
		return false
	}
	return sema.name_in_the_way(found.session, found.file, at, name) == nil
}

@(private)
is_identifier :: proc(name: string) -> bool {
	if name == "" || name == "_" || name == "context" {
		return false
	}
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, name, "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	token := tokenizer.scan(&scanner)
	return token.kind == .Ident && token.text == name && scanner.error_count == 0
}
