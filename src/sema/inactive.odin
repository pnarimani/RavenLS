package sema

import "../syntax"
import "../workspace"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

@(private)
Dead_Code :: struct {
	in_program: ^Package_File,
	text:       string,
	generics:   [dynamic]Span,
	spans:      [dynamic]Span,
}

inactive_code :: proc(session: ^Session, file: ^syntax.File, allocator := context.allocator) -> []Span {
	if os.is_absolute_path(file.path) && !workspace.is_package_file(os.base(file.path), session.files.view.settings.target) {
		return whole_of(file, allocator)
	}
	has_conditions := strings.contains(file.text, "when")
	if !has_conditions && !strings.contains(file.text, "#+") {
		return {}
	}
	c := program_of(session)
	in_program := file_in_program(c, file)
	if in_program == nil || is_cancelled(c) || is_documentation(c, in_program.package_) {
		return {}
	}
	if !is_built_for(&in_program.table.declarations, c.settings.target) {
		return whole_of(file, allocator)
	}
	if !has_conditions {
		return {}
	}
	c.owner = in_program.package_
	dead := Dead_Code {
		in_program = in_program,
		text       = file.text,
		generics   = make([dynamic]Span, context.temp_allocator),
		spans      = make([dynamic]Span, context.temp_allocator),
	}
	with_conditions := make([dynamic]^ast.Stmt, context.temp_allocator)
	for declaration in syntax.tree(file).decls {
		start, end := syntax.extent_of(declaration)
		if strings.contains(file.text[start:clamp(end, start, len(file.text))], "when") {
			append(&with_conditions, declaration)
			find_generics(c, in_program, declaration, &dead.generics)
		}
	}
	record_file_level(c, &dead, with_conditions[:])
	visit := Visit{c = c, span = {0, len(file.text)}, innermost = in_program.scope, dead = &dead}
	visit_declarations(&visit, in_program, with_conditions[:])
	if c.is_aborted {
		return {}
	}
	return outermost_of(dead.spans[:], allocator)
}

@(private = "file")
whole_of :: proc(file: ^syntax.File, allocator := context.allocator) -> []Span {
	spans := make([]Span, 1, allocator)
	spans[0] = {0, len(strings.trim_right(file.text, "\r\n"))}
	return spans
}

@(private = "file")
is_documentation :: proc(c: ^Program, package_: ^Package) -> bool {
	return package_ == builtin_package(c) || package_ == intrinsics_package(c)
}

@(private = "file")
find_generics :: proc(c: ^Program, file: ^Package_File, declaration: ^ast.Stmt, generics: ^[dynamic]Span) {
	Search :: struct {
		text:     string,
		generics: ^[dynamic]Span,
	}
	search := Search{file.file.text, generics}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			search := (^Search)(visitor.data)
			if literal, is_literal := node.derived.(^ast.Proc_Lit); is_literal && literal.type != nil {
				if strings.contains(search.text[literal.type.pos.offset:literal.type.end.offset], "$") {
					append(search.generics, Span{literal.pos.offset, literal.end.offset})
				}
			}
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, file.file, declaration, bodies_of(file.package_))
}

@(private = "file")
record_file_level :: proc(c: ^Program, dead: ^Dead_Code, statements: []^ast.Stmt) {
	for statement in statements {
		if statement == nil || c.is_aborted {
			continue
		}
		#partial switch node in statement.derived {
		case ^ast.When_Stmt:
			record_dead(c, dead, dead.in_program.scope, node)
			record_file_level(c, dead, {node.body, node.else_stmt})
		case ^ast.Block_Stmt:
			record_file_level(c, dead, node.stmts)
		case ^ast.Foreign_Block_Decl:
			record_file_level(c, dead, {node.body})
		}
	}
}

@(private)
record_dead :: proc(c: ^Program, dead: ^Dead_Code, scope: ^Scope, node: ^ast.When_Stmt) {
	if node.cond == nil || node.body == nil {
		return
	}
	value, is_decided := decided_condition(c, dead, scope, node.cond)
	if !is_decided {
		return
	}
	if !value {
		append(&dead.spans, Span{node.body.pos.offset, node.body.end.offset})
		return
	}
	if node.else_stmt == nil {
		return
	}
	start := node.body.end.offset
	if word := strings.index(dead.text[start:max(start, node.else_stmt.pos.offset)], "else"); word >= 0 {
		start += word
	}
	append(&dead.spans, Span{start, node.else_stmt.end.offset})
}

@(private = "file")
decided_condition :: proc(c: ^Program, dead: ^Dead_Code, scope: ^Scope, condition: ^ast.Expr) -> (value, is_decided: bool) {
	was_undecided := c.is_undecided
	c.is_undecided = false
	defer c.is_undecided ||= was_undecided
	operand := check_expression(c, scope, condition)
	if c.is_undecided || c.is_aborted || !is_known_to_the_server(c, dead, condition) {
		return
	}
	return operand.value.(bool)
}

@(private = "file")
is_known_to_the_server :: proc(c: ^Program, dead: ^Dead_Code, condition: ^ast.Expr) -> bool {
	Search :: struct {
		c:          ^Program,
		dead:       ^Dead_Code,
		is_generic: bool,
		is_known:   bool,
	}
	search := Search{c, dead, false, true}
	for extent in dead.generics {
		search.is_generic ||= extent.start <= condition.pos.offset && condition.pos.offset < extent.end
	}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil || !search.is_known {
				return nil
			}
			#partial switch value in node.derived {
			case ^ast.Selector_Expr:
				ast.walk(visitor, value.expr)
				return nil
			case ^ast.Ident:
				symbol := symbol_of_node(search.c, search.dead.in_program, value)
				if symbol == nil {
					search.is_known = false
				} else if symbol.file == nil {
					search.is_known = !is_chosen_when_building(search.c, value.name)
				} else if search.is_generic && symbol.scope != nil && symbol.scope.kind != .File {
					search.is_known = false
				}
			}
			return visitor
		},
	}
	ast.walk(&visitor, condition)
	return search.is_known
}

@(private = "file")
is_chosen_when_building :: proc(c: ^Program, name: string) -> bool {
	switch name {
	case "ODIN_DEBUG":
		return !has_check_flag(c, "-debug")
	case "ODIN_DISABLE_ASSERT":
		return !has_check_flag(c, "-disable-assert")
	case "ODIN_NO_BOUNDS_CHECK":
		return !has_check_flag(c, "-no-bounds-check")
	case "ODIN_NO_TYPE_ASSERT":
		return !has_check_flag(c, "-no-type-assert")
	}
	names := []string{"ODIN_TEST", "ODIN_DEFAULT_TO_NIL_ALLOCATOR", "ODIN_DEFAULT_TO_PANIC_ALLOCATOR", "ODIN_NO_CRT", "ODIN_NO_ENTRY_POINT", "ODIN_NO_RTTI", "ODIN_FOREIGN_ERROR_PROCEDURES"}
	return slice.contains(names, name)
}

@(private = "file")
outermost_of :: proc(spans: []Span, allocator := context.allocator) -> []Span {
	slice.sort_by(spans, proc(a, b: Span) -> bool {
		return a.start < b.start || a.start == b.start && a.end > b.end
	})
	kept := make([dynamic]Span, allocator)
	for span in spans {
		if len(kept) == 0 || span.start >= kept[len(kept) - 1].end {
			append(&kept, span)
		}
	}
	return kept[:]
}
