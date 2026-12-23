package documentation

import "../sema"
import "../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

MAX_VALUE_LENGTH :: 80
MAX_LINES :: 60

@(private = "file", rodata)
ATTRIBUTES_FOR_CALLERS := []string {
	"deferred_in",
	"deferred_in_by_ptr",
	"deferred_in_out",
	"deferred_in_out_by_ptr",
	"deferred_none",
	"deferred_out",
	"deferred_out_by_ptr",
	"deprecated",
	"disabled",
	"enable_target_feature",
	"export",
	"fini",
	"init",
	"link_name",
	"private",
	"require_results",
	"require_target_feature",
	"rodata",
	"static",
	"test",
	"thread_local",
}

declaration_of :: proc(session: ^sema.Session, symbol: ^sema.Symbol, allocator := context.allocator) -> string {
	if symbol.node == nil {
		return ""
	}
	b := strings.builder_make(allocator)
	if symbol.kind == .Label {
		strings.write_string(&b, line_from(symbol.file, symbol.ident.pos.offset))
		return strings.to_string(b)
	}
	#partial switch node in symbol.node.derived {
	case ^ast.Value_Decl:
		write_attributes(&b, symbol.file, node.attributes[:])
		write_value(session, &b, symbol, node)
	case ^ast.Field:
		write_field(&b, symbol, node)
	case ^ast.Bit_Field_Field, ^ast.Ident, ^ast.Field_Value, ^ast.Foreign_Import_Decl, ^ast.Import_Decl:
		strings.write_string(&b, source_of(symbol.file, symbol.node))
	case:
		write_typed_name(session, &b, symbol)
	}
	return shortened(strings.to_string(b), allocator)
}

typed_name :: proc(session: ^sema.Session, symbol: ^sema.Symbol, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	write_typed_name(session, &b, symbol)
	return strings.to_string(b)
}

@(private = "file")
write_attributes :: proc(b: ^strings.Builder, file: ^syntax.File, attributes: []^ast.Attribute) {
	in_order := slice.clone(attributes, context.temp_allocator)
	slice.sort_by(in_order, proc(a, b: ^ast.Attribute) -> bool {
		return a.pos.offset < b.pos.offset
	})
	count := 0
	for attribute in in_order {
		for element in attribute.elems {
			name := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				name = pair.field
			}
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && slice.contains(ATTRIBUTES_FOR_CALLERS, ident.name) {
				strings.write_string(b, "@(" if count == 0 else ", ")
				strings.write_string(b, source_of(file, element))
				count += 1
			}
		}
	}
	if count > 0 {
		strings.write_string(b, ")\n")
	}
}

@(private = "file")
write_value :: proc(session: ^sema.Session, b: ^strings.Builder, symbol: ^sema.Symbol, node: ^ast.Value_Decl) {
	file := symbol.file
	value := node.values[symbol.index] if symbol.index < len(node.values) else nil
	if node.is_using {
		strings.write_string(b, "using ")
	}
	if node.is_mutable {
		if node.type == nil {
			write_typed_name(session, b, symbol)
		} else {
			strings.write_string(b, symbol.name)
			strings.write_string(b, ": ")
			strings.write_string(b, source_of(file, node.type))
		}
		if value != nil && len(node.values) == len(node.names) {
			if text := source_of(file, value); len(text) <= MAX_VALUE_LENGTH && !strings.contains_rune(text, '\n') {
				strings.write_string(b, " = ")
				strings.write_string(b, text)
			}
		}
		return
	}
	strings.write_string(b, symbol.name)
	if node.type == nil {
		strings.write_string(b, " :: ")
	} else {
		strings.write_string(b, " : ")
		strings.write_string(b, source_of(file, node.type))
		strings.write_string(b, " : ")
	}
	if value == nil {
		return
	}
	end := value.end.offset
	if literal, is_procedure := value.derived.(^ast.Proc_Lit); is_procedure && literal.body != nil {
		end = literal.body.pos.offset
	}
	strings.write_string(b, strings.trim_right_space(strings.trim_suffix(source_between(file, value.pos.offset, end), "---")))
}

@(private = "file")
write_typed_name :: proc(session: ^sema.Session, b: ^strings.Builder, symbol: ^sema.Symbol) {
	strings.write_string(b, symbol.name)
	strings.write_string(b, ": ")
	strings.write_string(b, sema.text_of_type(session, sema.type_of(session, symbol), context.temp_allocator))
}

@(private = "file")
write_field :: proc(b: ^strings.Builder, symbol: ^sema.Symbol, field: ^ast.Field) {
	for flag in field.flags {
		#partial switch flag {
		case .Using, .No_Alias, .C_Vararg, .Const, .Any_Int, .Subtype, .Soa_Split, .By_Ptr, .No_Broadcast, .No_Capture:
			strings.write_string(b, ast.field_flag_strings[flag])
			strings.write_string(b, " ")
		}
	}
	if .Polymorphic in symbol.flags {
		strings.write_string(b, "$")
	}
	strings.write_string(b, symbol.name)
	if field.type != nil {
		strings.write_string(b, ": ")
		if _, is_variadic := field.type.derived.(^ast.Ellipsis); is_variadic && !strings.has_prefix(symbol.file.text[field.type.pos.offset:], "..") {
			strings.write_string(b, "..")
		}
		strings.write_string(b, source_of(symbol.file, field.type))
	}
	if field.default_value != nil {
		strings.write_string(b, " := " if field.type == nil else " = ")
		strings.write_string(b, source_of(symbol.file, field.default_value))
	}
	if field.tag.text != "" {
		strings.write_string(b, " ")
		strings.write_string(b, field.tag.text)
	}
}

value_of :: proc(symbol: ^sema.Symbol) -> ^ast.Expr {
	if symbol == nil || symbol.node == nil {
		return nil
	}
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	return declaration.values[symbol.index] if is_declaration && symbol.index < len(declaration.values) else nil
}

results_of :: proc(file: ^syntax.File, type: ^ast.Proc_Type) -> string {
	start := type.params.end.offset
	arrow := strings.index(file.text[start:type.end.offset], "->")
	return strings.concatenate({" ", file.text[start + arrow:type.end.offset]}) if arrow >= 0 else ""
}

@(private = "file")
shortened :: proc(declaration: string, allocator := context.allocator) -> string {
	count := strings.count(declaration, "\n") + 1
	if count <= MAX_LINES + 2 {
		return declaration
	}
	end := 0
	for _ in 0 ..< MAX_LINES {
		end += strings.index_byte(declaration[end:], '\n') + 1
	}
	last := strings.last_index_byte(declaration, '\n') + 1
	b := strings.builder_make(0, end + 64, allocator)
	fmt.sbprintf(&b, "%s\t// %d more lines\n%s", declaration[:end], count - MAX_LINES - 1, declaration[last:])
	return strings.to_string(b)
}

@(private = "file")
line_from :: proc(file: ^syntax.File, start: int) -> string {
	line := file.text[start:]
	if end := strings.index_byte(line, '\n'); end >= 0 {
		line = line[:end]
	}
	return strings.trim_right_space(strings.trim_suffix(strings.trim_right_space(line), "{"))
}

@(private)
source_of :: proc(file: ^syntax.File, node: ^ast.Node) -> string {
	return source_between(file, node.pos.offset, node.end.offset)
}

@(private = "file")
source_between :: proc(file: ^syntax.File, start, end: int) -> string {
	source := strings.trim_space(file.text[start:end])
	if !strings.contains_rune(source, '\n') {
		return source
	}
	line_start := strings.last_index_byte(file.text[:start], '\n') + 1
	indentation := 0
	for file.text[line_start + indentation] == '\t' || file.text[line_start + indentation] == ' ' {
		indentation += 1
	}
	if indentation == 0 {
		return source
	}
	b := strings.builder_make(0, len(source), context.temp_allocator)
	is_first := true
	for line in strings.split_iterator(&source, "\n") {
		if !is_first {
			strings.write_byte(&b, '\n')
		}
		strings.write_string(&b, line if is_first else strings.trim_prefix(line, file.text[line_start:][:indentation]))
		is_first = false
	}
	return strings.to_string(b)
}
