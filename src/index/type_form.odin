package index

import "../workspace"
import "../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strconv"
import "core:strings"

ANYTHING :: "$"
ANY_INTEGER :: "#any_int"

@(private)
Imported :: struct {
	name:      string,
	path:      string,
	directory: string,
}

@(private = "file")
Writer :: struct {
	collector:     ^Collector,
	form:          strings.Builder,
	generic_names: [dynamic]string,
	parameters:    ^ast.Field_List,
	is_unknown:    bool,
}

@(private)
type_of_first_parameter :: proc(collector: ^Collector, type: ^ast.Proc_Type) -> string {
	if type.params == nil || len(type.params.list) == 0 {
		return ""
	}
	first := type.params.list[0]
	if .Any_Int in first.flags {
		return ANY_INTEGER
	}
	if first.type == nil {
		return type_of_literal(first.default_value)
	}
	writer := begin_writing(collector)
	if type.generic {
		for field in type.params.list {
			for name in field.names {
				collect_generic_names(&writer, name)
			}
			collect_generic_names(&writer, field.type)
		}
	}
	return finish_writing(&writer, first.type)
}

@(private)
type_form :: proc(collector: ^Collector, type: ^ast.Expr) -> string {
	writer := begin_writing(collector)
	return finish_writing(&writer, type)
}

@(private)
type_of_field :: proc(collector: ^Collector, type: ^ast.Expr, parameters: ^ast.Field_List) -> string {
	writer := begin_writing(collector)
	writer.parameters = parameters
	return finish_writing(&writer, type)
}

@(private)
type_of_literal :: proc(value: ^ast.Expr) -> string {
	if value == nil {
		return ""
	}
	#partial switch node in value.derived {
	case ^ast.Basic_Lit:
		#partial switch node.tok.kind {
		case .Integer:
			return CERTAINLY_PREDECLARED + "int"
		case .Float:
			return CERTAINLY_PREDECLARED + "f64"
		case .Rune:
			return CERTAINLY_PREDECLARED + "rune"
		case .String:
			return CERTAINLY_PREDECLARED + "string"
		}
	case ^ast.Ident:
		if node.name == "true" || node.name == "false" {
			return CERTAINLY_PREDECLARED + "bool"
		}
	}
	return ""
}

@(private = "file")
begin_writing :: proc(collector: ^Collector) -> Writer {
	return {collector = collector, form = strings.builder_make(context.temp_allocator), generic_names = make([dynamic]string, context.temp_allocator)}
}

@(private = "file")
finish_writing :: proc(writer: ^Writer, type: ^ast.Expr) -> string {
	write_type(writer, type)
	return "" if writer.is_unknown else strings.clone(strings.to_string(writer.form))
}

@(private = "file")
collect_generic_names :: proc(writer: ^Writer, expression: ^ast.Expr) {
	if expression == nil {
		return
	}
	visitor := ast.Visitor {
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node != nil {
				if generic, is_generic := node.derived.(^ast.Poly_Type); is_generic && generic.type != nil {
					append(&(^Writer)(visitor.data).generic_names, generic.type.name)
				}
			}
			return visitor
		},
		data = writer,
	}
	ast.walk(&visitor, expression)
}

@(private = "file")
write_type :: proc(writer: ^Writer, type: ^ast.Expr) {
	if type == nil {
		writer.is_unknown = true
		return
	}
	form := &writer.form
	#partial switch node in type.derived {
	case ^ast.Ident:
		write_name(writer, node.name)
	case ^ast.Selector_Expr:
		write_imported_name(writer, node)
	case ^ast.Poly_Type:
		if node.specialization != nil {
			write_type(writer, node.specialization)
		} else {
			strings.write_string(form, ANYTHING)
		}
	case ^ast.Typeid_Type:
		strings.write_string(form, "typeid")
	case ^ast.Pointer_Type:
		strings.write_byte(form, '^')
		write_type(writer, node.elem)
	case ^ast.Multi_Pointer_Type:
		strings.write_string(form, "[^]")
		write_type(writer, node.elem)
	case ^ast.Array_Type:
		write_layout(writer, node.tag)
		strings.write_byte(form, '[')
		if node.len != nil {
			write_constant(writer, node.len)
		}
		strings.write_byte(form, ']')
		write_type(writer, node.elem)
	case ^ast.Dynamic_Array_Type:
		write_layout(writer, node.tag)
		strings.write_string(form, "[dynamic]")
		write_type(writer, node.elem)
	case ^ast.Fixed_Capacity_Dynamic_Array_Type:
		write_layout(writer, node.tag)
		strings.write_string(form, "[dynamic;")
		write_constant(writer, node.capacity)
		strings.write_byte(form, ']')
		write_type(writer, node.elem)
	case ^ast.Map_Type:
		strings.write_string(form, "map[")
		write_type(writer, node.key)
		strings.write_byte(form, ']')
		write_type(writer, node.value)
	case ^ast.Matrix_Type:
		strings.write_string(form, "matrix[")
		write_constant(writer, node.row_count)
		strings.write_byte(form, ',')
		write_constant(writer, node.column_count)
		strings.write_byte(form, ']')
		write_type(writer, node.elem)
	case ^ast.Bit_Set_Type:
		strings.write_string(form, "bit_set[")
		write_element_of_set(writer, node.elem)
		strings.write_byte(form, ']')
	case ^ast.Proc_Type:
		strings.write_string(form, "proc")
	case ^ast.Struct_Type:
		strings.write_string(form, "struct")
	case ^ast.Union_Type:
		strings.write_string(form, "union")
	case ^ast.Enum_Type:
		strings.write_string(form, "enum")
	case ^ast.Bit_Field_Type:
		strings.write_string(form, "bit_field")
	case ^ast.Distinct_Type:
		write_type(writer, node.type)
	case ^ast.Helper_Type:
		write_type(writer, node.type)
	case ^ast.Paren_Expr:
		write_type(writer, node.expr)
	case ^ast.Ellipsis:
		write_type(writer, node.expr)
	case ^ast.Call_Expr:
		write_type(writer, node.expr)
		strings.write_byte(form, '(')
		for argument, i in node.args {
			if i > 0 {
				strings.write_byte(form, ',')
			}
			write_argument(writer, argument)
		}
		strings.write_byte(form, ')')
	case:
		writer.is_unknown = true
	}
}

@(private = "file")
write_name :: proc(writer: ^Writer, name: string) {
	for generic in writer.generic_names {
		if generic == name {
			strings.write_string(&writer.form, ANYTHING)
			return
		}
	}
	if number, is_parameter := number_of_parameter(writer.parameters, name); is_parameter {
		strings.write_string(&writer.form, ANYTHING)
		strings.write_int(&writer.form, number)
		return
	}
	if is_predeclared(name) {
		strings.write_string(&writer.form, "u8" if name == "byte" else name)
		return
	}
	write_named_type(&writer.form, writer.collector.place.directory, name)
}

@(private = "file")
number_of_parameter :: proc(parameters: ^ast.Field_List, name: string) -> (number: int, ok: bool) {
	if parameters == nil {
		return
	}
	for field in parameters.list {
		for declared in field.names {
			written := declared
			if generic, is_generic := declared.derived.(^ast.Poly_Type); is_generic {
				written = generic.type
			}
			if ident, is_ident := written.derived.(^ast.Ident); is_ident && ident.name == name {
				return number, true
			}
			number += 1
		}
	}
	return
}

@(private = "file")
write_imported_name :: proc(writer: ^Writer, node: ^ast.Selector_Expr) {
	alias, is_ident := node.expr.derived.(^ast.Ident)
	if is_ident && node.field != nil {
		if path_of_import(writer.collector, alias.name) == "base:builtin" && is_predeclared(node.field.name) {
			strings.write_string(&writer.form, CERTAINLY_PREDECLARED)
			strings.write_string(&writer.form, "u8" if node.field.name == "byte" else node.field.name)
			return
		}
		if directory := directory_of_import(writer.collector, alias.name); directory != "" {
			write_named_type(&writer.form, directory, node.field.name)
			return
		}
	}
	writer.is_unknown = true
}

write_named_type :: proc(form: ^strings.Builder, directory, name: string) {
	strings.write_byte(form, '"')
	strings.write_string(form, directory)
	strings.write_string(form, `".`)
	strings.write_string(form, name)
}

@(private = "file")
write_layout :: proc(writer: ^Writer, tag: ^ast.Expr) {
	if tag == nil {
		return
	}
	expression := tag
	if call, is_call := tag.derived.(^ast.Call_Expr); is_call {
		expression = call.expr
	}
	if directive, is_directive := expression.derived.(^ast.Basic_Directive); is_directive && (directive.name == "soa" || directive.name == "simd") {
		strings.write_byte(&writer.form, '#')
		strings.write_string(&writer.form, directive.name)
	}
}

@(private = "file")
write_constant :: proc(writer: ^Writer, value: ^ast.Expr) {
	if value != nil {
		if literal, is_literal := value.derived.(^ast.Basic_Lit); is_literal && literal.tok.kind == tokenizer.Token_Kind.Integer {
			if number, is_valid := strconv.parse_u64(literal.tok.text); is_valid {
				strings.write_u64(&writer.form, number)
				return
			}
		}
	}
	strings.write_string(&writer.form, ANYTHING)
}

@(private = "file")
write_argument :: proc(writer: ^Writer, argument: ^ast.Expr) {
	#partial switch _ in argument.derived {
	case ^ast.Basic_Lit:
		write_constant(writer, argument)
	case ^ast.Field_Value, ^ast.Binary_Expr, ^ast.Unary_Expr:
		strings.write_string(&writer.form, ANYTHING)
	case:
		write_type(writer, argument)
	}
}

@(private = "file")
write_element_of_set :: proc(writer: ^Writer, element: ^ast.Expr) {
	if element != nil {
		#partial switch _ in element.derived {
		case ^ast.Ident, ^ast.Selector_Expr, ^ast.Poly_Type:
			write_type(writer, element)
			return
		}
	}
	strings.write_string(&writer.form, ANYTHING)
}

@(private = "file")
path_of_import :: proc(collector: ^Collector, name: string) -> string {
	for imported in collector.imported {
		if imported.name == name {
			return imported.path
		}
	}
	return ""
}

@(private)
directory_of_import :: proc(collector: ^Collector, name: string) -> string {
	for &imported in collector.imported {
		if imported.name != name {
			continue
		}
		return resolved_directory(collector, &imported)
	}
	return ""
}

@(private)
resolved_directory :: proc(collector: ^Collector, imported: ^Imported) -> string {
	if imported.directory == "" {
		imported.directory, _ = workspace.resolve_import(collector.settings, collector.place.directory, imported.path)
	}
	return imported.directory
}

@(private)
add_written_imports :: proc(collector: ^Collector) {
	all := make([dynamic]Imported, context.temp_allocator)
	append(&all, ..collector.imported)
	for path in syntax.written_imports(collector.file, context.temp_allocator) {
		is_known := false
		for imported in all {
			is_known ||= imported.path == path
		}
		if !is_known {
			append(&all, Imported{path[strings.last_index_any(path, "/:") + 1:], path, ""})
		}
	}
	collector.imported = all[:]
}

@(private)
collect_imports :: proc(collector: ^Collector) {
	collector.imported = make([]Imported, len(collector.tree.imports), context.temp_allocator)
	for node, i in collector.tree.imports {
		path := node.relpath.text
		if len(path) < 2 {
			continue
		}
		path = path[1:len(path) - 1]
		name := node.name.text
		if name == "" {
			name = path[strings.last_index_any(path, "/:") + 1:]
		}
		collector.imported[i] = {name, path, ""}
	}
}
