package index

import "../syntax"
import "../text"
import "../workspace"
import "base:runtime"
import "core:odin/ast"
import "core:odin/parser"
import "core:strings"

Place :: struct {
	directory:       string,
	import_path:     string,
	is_in_workspace: bool,
}

Draft :: struct {
	path:         string,
	place:        Place,
	package_name: string,
	is_active:    bool,
	declarations: [dynamic]Draft_Declaration,
}

Draft_Declaration :: struct {
	name:       string,
	signature:  string,
	type:       string,
	kind:       Kind,
	flags:      Flags,
	start, end: u32,
	name_start: u32,
	line:       u32,
	column:     u32,
	utf16:      u32,
}

@(private)
Collector :: struct {
	using draft: Draft,
	file:        ^syntax.File,
	tree:        ^ast.File,
	settings:    ^workspace.Settings,
	allocator:   runtime.Allocator,
}

draft_file :: proc(file: ^syntax.File, place: Place, settings: ^workspace.Settings, allocator := context.allocator) -> Draft {
	context.allocator = allocator
	collector := Collector {
		file      = file,
		tree      = syntax.tree(file),
		settings  = settings,
		allocator = allocator,
	}
	collector.path = file.path
	collector.place = place
	collector.package_name = collector.tree.pkg_name
	collector.declarations = make([dynamic]Draft_Declaration, 0, len(collector.tree.decls))
	tags := tags_of_file(file)
	collector.is_active = parser.match_build_tags(tags, {os = settings.target.os, arch = settings.target.arch})
	if !collector.is_active {
		return collector.draft
	}
	visibility := flags_of_file(tags)
	for statement in collector.tree.decls {
		collect(&collector, statement, visibility)
	}
	return collector.draft
}

@(private = "file")
collect :: proc(collector: ^Collector, statement: ^ast.Stmt, inherited: Flags) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Value_Decl:
		collect_values(collector, node, inherited)
	case ^ast.Foreign_Import_Decl:
		if node.name != nil {
			add(collector, node.name, {kind = .Foreign_Library, flags = flags_of_attributes(node.attributes[:], inherited), start = u32(node.pos.offset), end = u32(node.end.offset)})
		}
	case ^ast.Foreign_Block_Decl:
		collect(collector, node.body, flags_of_attributes(node.attributes[:], inherited) + {.Foreign})
	case ^ast.Block_Stmt:
		for inner in node.stmts {
			collect(collector, inner, inherited)
		}
	case ^ast.When_Stmt:
		switch truth_of(collector, node.cond) {
		case .True:
			collect(collector, node.body, inherited)
		case .False:
			collect(collector, node.else_stmt, inherited)
		case .Unknown:
			collect(collector, node.body, inherited + {.Conditional})
			collect(collector, node.else_stmt, inherited + {.Conditional})
		}
	}
}

@(private = "file")
collect_values :: proc(collector: ^Collector, node: ^ast.Value_Decl, inherited: Flags) {
	flags := flags_of_attributes(node.attributes[:], inherited)
	for name, i in node.names {
		value := node.values[i] if i < len(node.values) else nil
		declaration := Draft_Declaration {
			start = u32(node.pos.offset),
			end   = u32(value.end.offset if value != nil else node.end.offset),
		}
		if node.is_mutable || value == nil {
			declaration.kind = .Variable
			declaration.flags = flags
			declaration.signature = typed_value(collector.file.text, node.type, value, " = ")
		} else {
			reading := read_value(collector.file.text, value)
			declaration.kind = reading.kind
			declaration.flags = flags + reading.flags
			declaration.signature = reading.signature
			if node.type != nil {
				declaration.signature = typed_value(collector.file.text, node.type, value, " : ")
			}
		}
		add(collector, name, declaration)
	}
}

@(private = "file")
typed_value :: proc(code: string, type, value: ^ast.Expr, separator: string) -> string {
	written_type := one_line(code_of(code, type))
	if value == nil {
		return written_type
	}
	return strings.trim_left_space(strings.concatenate({written_type, separator, one_line(code_of(code, value))}))
}

@(private = "file")
add :: proc(collector: ^Collector, name: ^ast.Expr, declaration: Draft_Declaration) {
	ident, is_ident := name.derived.(^ast.Ident)
	if !is_ident || ident.name == "_" || ident.name == "" {
		return
	}
	declaration := declaration
	start := ident.pos.offset
	line := text.line_at(collector.file.lines, start)
	line_start := int(collector.file.lines[line])
	declaration.name = ident.name
	declaration.name_start = u32(start)
	declaration.line = u32(line)
	declaration.column = u32(start - line_start)
	declaration.utf16 = text.length_in(collector.file.text[line_start:start], .Utf16)
	append(&collector.declarations, declaration)
}
