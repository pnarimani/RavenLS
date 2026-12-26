package index

import "../syntax"
import "../text"
import "../workspace"
import "core:odin/ast"
import "core:os"
import "core:strings"

Place :: struct {
	directory:       string,
	import_path:     string,
	is_in_workspace: bool,
	is_outside:      bool,
	link:            string,
}

Draft :: struct {
	path:         string,
	place:        Place,
	package_name: string,
	is_active:    bool,
	is_generic:   bool,
	pauses:       bool,
	length:       u32,
	filter:       []u64,
	imports:      []u64,
	declarations: [dynamic]Draft_Declaration,
	links:        [dynamic]Draft_Link,
	promotions:   [dynamic]Draft_Promotion,
	redeclared:   Names,

	known_in_package: Names,
}

@(private)
Draft_Link :: struct {
	owner: int,
	key:   u64,
	type:  string,
}

@(private)
Draft_Promotion :: struct {
	owner: int,
	type:  string,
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
	imported:    []Imported,
	elsewhere:   map[string]bool,
	open:        Open,
}

draft_file :: proc(file: ^syntax.File, place: Place, settings: ^workspace.Settings, allocator := context.allocator) -> Draft {
	context.allocator = allocator
	collector := Collector {
		file     = file,
		tree     = syntax.tree(file),
		settings = settings,
	}
	collector.path = strings.clone(file.path)
	collector.place = place
	collector.is_generic = strings.index_byte(file.text, '$') >= 0
	collector.length = u32(len(file.text))
	collector.package_name = strings.clone(collector.tree.pkg_name)
	collector.declarations = make([dynamic]Draft_Declaration, 0, len(collector.tree.decls))
	collector.links = make([dynamic]Draft_Link)
	collector.promotions = make([dynamic]Draft_Promotion)
	if place.is_in_workspace {
		collector.filter = filter_of_words(file.text)
	}
	tags := tags_of_file(file)
	collector.is_active = is_file_for(file, settings.target) || place.import_path == "base:intrinsics"
	collect_imports(&collector)
	if len(syntax.errors(file)) > 0 {
		add_written_imports(&collector)
	}
	collector.draft.imports = keys_of_imports(&collector)
	if !collector.is_active {
		return collector.draft
	}
	visibility := flags_of_file(tags)
	if place.import_path == "base:builtin" {
		visibility += {.Builtin}
	}
	if !workspace.is_for_every_target(os.base(file.path), syntax.tree(file).tags[:]) {
		visibility += {.Restricted}
	}
	for statement in collector.tree.decls {
		collect(&collector, statement, visibility)
	}
	return collector.draft
}

is_active :: proc(file: ^syntax.File, target: workspace.Target) -> bool {
	return is_file_for(file, target)
}

@(private = "file")
is_file_for :: proc(file: ^syntax.File, target: workspace.Target) -> bool {
	return workspace.belongs_to_target(os.base(file.path), syntax.tree(file).tags[:], target)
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
			add(collector, node.name, {kind = .Foreign_Library, flags = flags_of_library(node.attributes[:], inherited), start = u32(node.pos.offset), end = u32(node.end.offset)})
		}
	case ^ast.Foreign_Block_Decl:
		collect(collector, node.body, flags_of_attributes(node.attributes[:], inherited) + {.Foreign})
	case ^ast.Block_Stmt:
		for inner in node.stmts {
			collect(collector, inner, inherited)
		}
	case ^ast.When_Stmt:
		restricted := inherited + {.Restricted}
		truth := truth_of(collector, node.cond)
		if depends_on_flags(collector, node.cond) {
			collect_gated(collector, node, truth, restricted)
			return
		}
		switch truth {
		case .True:
			collect(collector, node.body, restricted)
		case .False:
			collect(collector, node.else_stmt, restricted)
		case .Unknown:
			collect_alternatives(collector, node, restricted + {.Conditional})
		}
	}
}

@(private = "file")
collect_gated :: proc(collector: ^Collector, node: ^ast.When_Stmt, truth: Truth, inherited: Flags) {
	first := len(collector.declarations)
	flags := inherited + {.Gated}
	switch truth {
	case .True:
		collect(collector, node.body, flags)
		collect_without(collector, first, node.else_stmt, flags + {.Untaken})
	case .False:
		collect(collector, node.else_stmt, flags)
		collect_without(collector, first, node.body, flags + {.Untaken})
	case .Unknown:
		collect_alternatives(collector, node, flags + {.Conditional})
	}
	if .Gated in inherited {
		return
	}
	for &declaration in collector.declarations[first:] {
		if is_in_every_branch(node, declaration.name) {
			declaration.flags -= {.Gated}
		}
	}
}

@(private = "file")
collect_alternatives :: proc(collector: ^Collector, node: ^ast.When_Stmt, flags: Flags) {
	first := len(collector.declarations)
	collect(collector, node.body, flags)
	collect_without(collector, first, node.else_stmt, flags)
}

@(private = "file")
collect_without :: proc(collector: ^Collector, first: int, statement: ^ast.Stmt, flags: Flags) {
	if statement == nil {
		return
	}
	outside := collector.elsewhere
	defer collector.elsewhere = outside
	collector.elsewhere = make(map[string]bool, context.temp_allocator)
	for name in outside {
		collector.elsewhere[name] = true
	}
	for declaration in collector.declarations[first:] {
		collector.elsewhere[declaration.name] = true
	}
	collect(collector, statement, flags)
}

@(private = "file")
collect_values :: proc(collector: ^Collector, node: ^ast.Value_Decl, inherited: Flags) {
	flags := flags_of_attributes(node.attributes[:], inherited)
	collector.pauses ||= is_tagged(node.attributes[:], PAUSES_TAG)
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
			declaration.type = type_form(collector, node.type) if node.type != nil else type_of_literal(value)
		} else {
			chosen := choose_value(collector, value)
			reading := read_value(collector.file.text, chosen)
			declaration.kind = reading.kind
			declaration.flags = flags + reading.flags
			declaration.signature = reading.signature
			declaration.type = type_of_value(collector, chosen)
			if node.type != nil {
				declaration.signature = typed_value(collector.file.text, node.type, value, " : ")
				declaration.type = type_form(collector, node.type)
			} else if can_rename(declaration) {
				declaration.flags += {.Renames}
			}
		}
		if add(collector, name, declaration) && !node.is_mutable && value != nil && .Untaken not_in flags {
			collect_links(collector, value)
		}
	}
}

@(private = "file")
can_rename :: proc(declaration: Draft_Declaration) -> bool {
	#partial switch declaration.kind {
	case .Alias, .Type, .Constant:
		return declaration.type != "" && .Distinct not_in declaration.flags
	}
	return false
}

@(private = "file")
collect_links :: proc(collector: ^Collector, value: ^ast.Expr) {
	owner := len(collector.declarations) - 1
	#partial switch node in value.derived {
	case ^ast.Proc_Group:
		for argument in node.args {
			member := argument
			if condition, is_binary := argument.derived.(^ast.Binary_Expr); is_binary && condition.op.kind == .Where {
				member = condition.left
			}
			#partial switch named in member.derived {
			case ^ast.Ident:
				append(&collector.links, Draft_Link{owner = owner, key = key_of_name(collector.place.directory, named.name)})
			case ^ast.Selector_Expr:
				if alias, is_ident := named.expr.derived.(^ast.Ident); is_ident && named.field != nil {
					append(&collector.links, Draft_Link{owner = owner, key = key_of_name(directory_of_import(collector, alias.name), named.field.name)})
				}
			}
		}
	case ^ast.Union_Type:
		if node.poly_params != nil {
			return
		}
		for variant in node.variants {
			if type := type_form(collector, variant); type != "" {
				append(&collector.links, Draft_Link{owner = owner, type = type})
			}
		}
	case ^ast.Struct_Type:
		if node.fields == nil {
			return
		}
		for field in node.fields.list {
			if .Using in field.flags || .Subtype in field.flags {
				append(&collector.promotions, Draft_Promotion{owner, type_of_field(collector, field.type, node.poly_params)})
			}
		}
	}
}

@(private = "file")
type_of_value :: proc(collector: ^Collector, value: ^ast.Expr) -> string {
	#partial switch node in value.derived {
	case ^ast.Proc_Lit:
		return type_of_first_parameter(collector, node.type)
	case ^ast.Call_Expr:
		if is_type_instance(node) {
			return type_form(collector, node)
		}
	case ^ast.Proc_Group, ^ast.Basic_Lit, ^ast.Unary_Expr, ^ast.Binary_Expr, ^ast.Comp_Lit:
	case ^ast.Ident:
		if node.name != "true" && node.name != "false" && node.name != "nil" {
			return type_form(collector, node)
		}
	case:
		return type_form(collector, value)
	}
	return ""
}

@(private = "file")
is_type_instance :: proc(node: ^ast.Call_Expr) -> bool {
	name: string
	#partial switch callee in node.expr.derived {
	case ^ast.Ident:
		name = callee.name
	case ^ast.Selector_Expr:
		if callee.field != nil {
			name = callee.field.name
		}
	}
	return name != "" && name[0] >= 'A' && name[0] <= 'Z'
}

typed_value :: proc(code: string, type, value: ^ast.Expr, separator: string) -> string {
	written_type := one_line(code_of(code, type))
	if value == nil {
		return written_type
	}
	return strings.trim_left_space(strings.concatenate({written_type, separator, one_line(code_of(code, value))}))
}

@(private = "file")
add :: proc(collector: ^Collector, name: ^ast.Expr, declaration: Draft_Declaration) -> bool {
	ident, is_ident := name.derived.(^ast.Ident)
	if !is_ident || ident.name == "_" || ident.name == "" || ident.name in collector.elsewhere {
		return false
	}
	declaration := declaration
	start := ident.pos.offset
	line := text.line_at(collector.file.lines, start)
	line_start := int(collector.file.lines[line])
	declaration.name = strings.clone(ident.name)
	declaration.name_start = u32(start)
	declaration.line = u32(line)
	declaration.column = u32(start - line_start)
	declaration.utf16 = text.length_in(collector.file.text[line_start:start], .Utf16)
	if number, is_known := number_of_predeclared(declaration.name); is_known && .Untaken not_in declaration.flags {
		collector.redeclared += {number}
	}
	append(&collector.declarations, declaration)
	return true
}

draft_unread :: proc(path: string, place: Place) -> Draft {
	return {path = path, place = place}
}
