package sema

import "../syntax"
import "../workspace"
import "core:odin/ast"
import "core:odin/parser"
import "core:strings"

Visibility :: enum u8 {
	Public,
	Package,
	File,
}

@(private)
Condition :: struct {
	statement: ^ast.When_Stmt,
	parent:    int,
	is_else:   bool,
}

@(private)
Declaration :: struct {
	name:          string,
	ident:         ^ast.Node,
	node:          ^ast.Stmt,
	foreign_block: ^ast.Foreign_Block_Decl,
	index:         int,
	condition:     int,
	next:          int,
	offset:        int,
	visibility:    Visibility,
	is_builtin:    bool,
}

NO_CONDITION :: -1

@(private)
NO_DECLARATION :: -1

@(private)
Method_Declaration :: struct {
	receiver:    string,
	name:        string,
	declaration: int,
}

Declarations :: struct {
	by_name:    map[string]int,
	all:        [dynamic]Declaration,
	conditions: [dynamic]Condition,
	usings:     [dynamic]int,
	methods:    [dynamic]Method_Declaration,
	tags:       parser.File_Tags,
	name:       string,
	is_for_variant: bool,
}

@(private)
collect_declarations :: proc(declarations: ^Declarations, file: ^syntax.File, allocator := context.allocator) {
	context.allocator = allocator
	tree := syntax.tree(file)
	declarations.name = tree.pkg_name
	declarations.is_for_variant = is_for_variant(tree)
	declarations.tags = parser.parse_file_tags(tree^)
	declarations.by_name = make(map[string]int)
	declarations.all = make([dynamic]Declaration)
	declarations.conditions = make([dynamic]Condition)
	declarations.usings = make([dynamic]int)
	declarations.methods = make([dynamic]Method_Declaration)

	collector := Collector {
		declarations = declarations,
		condition    = NO_CONDITION,
	}
	switch declarations.tags.private {
	case .Public:
	case .Package:
		collector.visibility = .Package
	case .File:
		collector.visibility = .File
	}
	collect_statements(&collector, tree.decls[:])
}

@(private = "file")
is_for_variant :: proc(tree: ^ast.File) -> bool {
	for tag in tree.tags {
		if !strings.has_prefix(tag.text, "#+build ") {
			continue
		}
		alternatives := tag.text[len("#+build "):]
		others := 0
		count := 0
		for alternative in strings.split_iterator(&alternatives, ",") {
			count += 1
			others += int(names_variant(alternative))
		}
		if others == count {
			return true
		}
	}
	return false
}

@(private = "file")
names_variant :: proc(alternative: string) -> bool {
	rest := alternative
	for system in strings.fields_iterator(&rest) {
		colon := strings.index_byte(system, ':')
		if colon > 0 && system[0] != '!' && system[colon + 1:] != "default" {
			return true
		}
	}
	return false
}

@(private)
is_built_for :: proc(declarations: ^Declarations, target: workspace.Target) -> bool {
	return !declarations.is_for_variant && parser.match_build_tags(declarations.tags, {os = target.os, arch = target.arch})
}

@(private)
Collector :: struct {
	declarations:  ^Declarations,
	foreign_block: ^ast.Foreign_Block_Decl,
	condition:     int,
	visibility:    Visibility,
}

@(private = "file")
collect_statements :: proc(collector: ^Collector, statements: []^ast.Stmt) {
	for statement in statements {
		collect_statement(collector, statement)
	}
}

@(private = "file")
add_method :: proc(collector: ^Collector, node: ^ast.Value_Decl, owner: ^ast.Expr) {
	receiver, is_known := ident_of(owner)
	if !is_known {
		return
	}
	index := len(collector.declarations.all) - 1
	name := collector.declarations.all[index].name
	if value, _ := attribute_value(node.attributes[:], "objc_name"); value != nil {
		if literal, is_literal := value.derived.(^ast.Basic_Lit); is_literal {
			name = strings.trim(literal.tok.text, "\"`")
		}
	}
	append(&collector.declarations.methods, Method_Declaration{receiver.name, name, index})
}

@(private = "file")
collect_statement :: proc(collector: ^Collector, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Value_Decl:
		visibility, is_builtin := read_visibility(node.attributes[:], collector.visibility)
		for name, i in node.names {
			ident := ident_of(name) or_continue
			add_declaration(collector, {name = ident.name, ident = ident, node = node, index = i, visibility = visibility, is_builtin = is_builtin})
		}
		if owner, is_method := attribute_value(node.attributes[:], "objc_type"); is_method {
			add_method(collector, node, owner)
		}
		if node.is_using {
			append(&collector.declarations.usings, len(collector.declarations.all) - 1)
		}
	case ^ast.Import_Decl:
		add_declaration(collector, {name = import_name(node), node = node, visibility = .File})
		if node.is_using {
			append(&collector.declarations.usings, len(collector.declarations.all) - 1)
		}
	case ^ast.Foreign_Import_Decl:
		if name := library_name(node); name != "" {
			add_declaration(collector, {name = name, ident = node.name, node = node, visibility = .Package})
		}
	case ^ast.Foreign_Block_Decl:
		inner := collector^
		inner.foreign_block = node
		inner.visibility, _ = read_visibility(node.attributes[:], collector.visibility)
		collect_statement(&inner, node.body)
	case ^ast.When_Stmt:
		inner := collector^
		inner.condition = add_condition(collector, node, is_else = false)
		collect_statement(&inner, node.body)
		if node.else_stmt != nil {
			inner.condition = add_condition(collector, node, is_else = true)
			collect_statement(&inner, node.else_stmt)
		}
	case ^ast.Block_Stmt:
		collect_statements(collector, node.stmts)
	}
}

@(private = "file")
add_condition :: proc(collector: ^Collector, node: ^ast.When_Stmt, is_else: bool) -> int {
	append(&collector.declarations.conditions, Condition{node, collector.condition, is_else})
	return len(collector.declarations.conditions) - 1
}

@(private = "file")
add_declaration :: proc(collector: ^Collector, declaration: Declaration) {
	added := declaration
	added.foreign_block = collector.foreign_block
	added.condition = collector.condition
	added.next = NO_DECLARATION
	added.offset = (added.ident if added.ident != nil else (^ast.Node)(added.node)).pos.offset
	declarations := collector.declarations
	index := len(declarations.all)
	if first, is_known := declarations.by_name[added.name]; is_known {
		last := first
		for declarations.all[last].next != NO_DECLARATION {
			last = declarations.all[last].next
		}
		declarations.all[last].next = index
	} else {
		declarations.by_name[added.name] = index
	}
	append(&declarations.all, added)
}

@(private)
ident_of :: proc(expression: ^ast.Expr) -> (ident: ^ast.Ident, ok: bool) {
	if expression == nil {
		return
	}
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return node, true
	case ^ast.Poly_Type:
		return node.type, node.type != nil
	case ^ast.Unary_Expr:
		return ident_of(node.expr)
	case ^ast.Paren_Expr:
		return ident_of(node.expr)
	}
	return
}

@(private = "file")
library_name :: proc(node: ^ast.Foreign_Import_Decl) -> string {
	if node.name != nil {
		return node.name.name
	}
	if len(node.fullpaths) == 0 {
		return ""
	}
	literal, is_literal := node.fullpaths[0].derived.(^ast.Basic_Lit)
	if !is_literal {
		return ""
	}
	path := strings.trim(literal.tok.text, "\"`")
	name := path[strings.last_index_any(path, ":/") + 1:]
	end := strings.index_byte(name, '.')
	return name if end < 0 else name[:end]
}

@(private)
import_name :: proc(node: ^ast.Import_Decl) -> string {
	if node.name.text != "" {
		return node.name.text
	}
	path := import_path(node)
	last := strings.last_index_any(path, "/:")
	return path[last + 1:]
}

@(private)
import_path :: proc(node: ^ast.Import_Decl) -> string {
	return strings.trim(node.relpath.text, "\"`")
}

@(private)
attribute_value :: proc(attributes: []^ast.Attribute, name: string) -> (value: ^ast.Expr, is_set: bool) {
	for attribute in attributes {
		for element in attribute.elems {
			#partial switch node in element.derived {
			case ^ast.Ident:
				if node.name == name {
					return nil, true
				}
			case ^ast.Field_Value:
				if ident, is_ident := ident_of(node.field); is_ident && ident.name == name {
					return node.value, true
				}
			}
		}
	}
	return
}

@(private = "file")
read_visibility :: proc(attributes: []^ast.Attribute, default: Visibility) -> (visibility: Visibility, is_builtin: bool) {
	if len(attributes) == 0 {
		return default, false
	}
	_, is_builtin = attribute_value(attributes, "builtin")
	value, is_private := attribute_value(attributes, "private")
	if !is_private {
		return default, is_builtin
	}
	literal, is_literal := node_as(value, ^ast.Basic_Lit)
	return .File if is_literal && strings.trim(literal.tok.text, "\"`") == "file" else .Package, is_builtin
}
