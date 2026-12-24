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
	settled:    map[^Symbol]bool,
	in_generic: bool,
}

inactive_code :: proc(session: ^Session, file: ^syntax.File, allocator := context.allocator) -> (spans, unsettled: []Span) {
	if os.is_absolute_path(file.path) && !workspace.is_package_file(os.base(file.path), session.files.view.settings.target) {
		return whole_of(file, allocator), nil
	}
	has_conditions := strings.contains(file.text, "when")
	if !has_conditions && !strings.contains(file.text, "#+") {
		return
	}
	c := program_of(session)
	in_program := file_in_program(c, file)
	if in_program == nil || is_cancelled(c) || is_documentation(c, in_program.package_) {
		return
	}
	if !is_built_for(&in_program.table.declarations, c.settings.target) {
		return whole_of(file, allocator), nil
	}
	if !has_conditions {
		return
	}
	c.owner = in_program.package_
	unsettled = unreadable_parts(file, allocator)
	dead := Dead_Code {
		in_program = in_program,
		text       = file.text,
		generics   = make([dynamic]Span, context.temp_allocator),
		spans      = make([dynamic]Span, context.temp_allocator),
		settled    = make(map[^Symbol]bool, context.temp_allocator),
	}
	with_conditions := make([dynamic]^ast.Stmt, context.temp_allocator)
	for declaration in syntax.tree(file).decls {
		start, end := syntax.extent_of(declaration)
		if !overlaps(unsettled, start, end) && strings.contains(file.text[start:clamp(end, start, len(file.text))], "when") {
			append(&with_conditions, declaration)
			find_generics(c, in_program, declaration, &dead.generics)
		}
	}
	record_file_level(c, &dead, with_conditions[:])
	visit := Visit{c = c, span = {0, len(file.text)}, innermost = in_program.scope, dead = &dead}
	visit_declarations(&visit, in_program, with_conditions[:])
	if c.is_aborted {
		return nil, unsettled
	}
	return outermost_of(dead.spans[:], allocator), unsettled
}

@(private = "file")
unreadable_parts :: proc(file: ^syntax.File, allocator := context.allocator) -> []Span {
	errors := syntax.errors(file)
	if len(errors) == 0 {
		return nil
	}
	starts := make([dynamic]int, context.temp_allocator)
	for declaration in syntax.tree(file).decls {
		start, _ := syntax.extent_of(declaration)
		append(&starts, start)
	}
	slice.sort(starts[:])
	is_unreadable := make([]bool, len(starts), context.temp_allocator)
	for error in errors {
		if len(starts) == 0 || error.offset < starts[0] {
			return whole_of(file, allocator)
		}
		last, _ := slice.binary_search(starts[:], error.offset)
		for i in max(last - 1, 0) ..= min(last, len(starts) - 1) {
			is_unreadable[i] |= starts[i] <= error.offset && (i + 1 >= len(starts) || error.offset <= starts[i + 1])
		}
	}
	parts := make([dynamic]Span, allocator)
	for start, i in starts {
		if is_unreadable[i] {
			append(&parts, Span{start, starts[i + 1] if i + 1 < len(starts) else len(file.text)})
		}
	}
	return parts[:]
}

@(private = "file")
overlaps :: proc(spans: []Span, start, end: int) -> bool {
	for span in spans {
		if start < span.end && end > span.start {
			return true
		}
	}
	return false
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
	if c.is_undecided || c.is_aborted {
		return
	}
	dead.in_generic = false
	for extent in dead.generics {
		dead.in_generic ||= extent.start <= condition.pos.offset && condition.pos.offset < extent.end
	}
	if !is_settled(c, dead, scope, condition) {
		return
	}
	return operand.value.(bool)
}

@(private = "file")
is_settled :: proc(c: ^Program, dead: ^Dead_Code, scope: ^Scope, expression: ^ast.Node) -> bool {
	Search :: struct {
		c:      ^Program,
		dead:   ^Dead_Code,
		scope:  ^Scope,
		result: bool,
	}
	if expression == nil {
		return true
	}
	search := Search{c, dead, scope, true}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil || !search.result {
				return nil
			}
			c, scope := search.c, search.scope
			#partial switch value in node.derived {
			case ^ast.Implicit_Selector_Expr:
				return nil
			case ^ast.Ident:
				search.result = is_name_settled(c, search.dead, check_expression(c, scope, value).symbol)
			case ^ast.Selector_Expr:
				if base := check_expression(c, scope, value.expr).symbol; base != nil && base.kind == .Import {
					search.result = is_name_settled(c, search.dead, check_expression(c, scope, value).symbol)
				} else {
					ast.walk(visitor, value.expr)
				}
				return nil
			case ^ast.Field_Value:
				ast.walk(visitor, value.value)
				return nil
			case ^ast.Proc_Lit:
				ast.walk(visitor, value.type)
				return nil
			case ^ast.Field:
				walk_both(visitor, value.type, value.default_value)
				return nil
			case ^ast.Enum_Type:
				walk_both(visitor, value.base_type, nil)
				for field in value.fields {
					if pair, is_pair := field.derived.(^ast.Field_Value); is_pair {
						ast.walk(visitor, pair.value)
					}
				}
				return nil
			case ^ast.Bit_Field_Type:
				walk_both(visitor, value.backing_type, nil)
				for field in value.fields {
					walk_both(visitor, field.type, field.bit_size)
				}
				return nil
			case ^ast.Call_Expr:
				if name, default, is_configured := configured(value); is_configured {
					if _, is_defined := defined_value(c, name); !is_defined {
						ast.walk(visitor, default)
					}
					return nil
				}
			}
			return visitor
		},
	}
	ast.walk(&visitor, expression)
	return search.result
}

@(private = "file")
walk_both :: proc(visitor: ^ast.Visitor, first, second: ^ast.Expr) {
	if first != nil {
		ast.walk(visitor, first)
	}
	if second != nil {
		ast.walk(visitor, second)
	}
}

@(private = "file")
configured :: proc(call: ^ast.Call_Expr) -> (name: string, default: ^ast.Expr, ok: bool) {
	directive := call.expr.derived.(^ast.Basic_Directive) or_return
	if directive.name != "config" || len(call.args) < 2 {
		return
	}
	ident := call.args[0].derived.(^ast.Ident) or_return
	return ident.name, call.args[1], true
}

@(private = "file")
is_name_settled :: proc(c: ^Program, dead: ^Dead_Code, symbol: ^Symbol) -> bool {
	if symbol == nil {
		return false
	}
	if symbol.builtin != .None && symbol.name == "has_target_feature" {
		return false
	}
	if symbol.file == nil {
		return symbol.kind != .Constant || is_fixed_by_the_target(c, symbol.name)
	}
	if symbol.kind == .Import || symbol.kind == .Builtin || symbol.scope == nil {
		return true
	}
	if dead.in_generic && symbol.scope.kind != .File {
		return false
	}
	if known, is_known := dead.settled[symbol]; is_known {
		return known
	}
	dead.settled[symbol] = true
	result := is_declaration_settled(c, dead, symbol) && is_place_settled(c, dead, symbol)
	dead.settled[symbol] = result
	return result
}

@(private = "file")
is_declaration_settled :: proc(c: ^Program, dead: ^Dead_Code, symbol: ^Symbol) -> bool {
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	if !is_declaration || !is_settled(c, dead, symbol.scope, declaration.type) {
		return false
	}
	values := declaration.values
	if symbol.index < len(values) {
		values = values[symbol.index:][:1]
	}
	for value in values {
		if !is_settled(c, dead, symbol.scope, value) {
			return false
		}
	}
	return true
}

@(private = "file")
is_place_settled :: proc(c: ^Program, dead: ^Dead_Code, symbol: ^Symbol) -> bool {
	Search :: struct {
		offset:     int,
		conditions: [dynamic]^ast.Expr,
	}
	file := symbol.scope.file
	search := Search{symbol.node.pos.offset, make([dynamic]^ast.Expr, context.temp_allocator)}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				return nil
			}
			if branch, is_branch := node.derived.(^ast.When_Stmt); is_branch && branch.pos.offset <= search.offset && search.offset < branch.end.offset {
				append(&search.conditions, branch.cond)
			}
			return visitor
		},
	}
	for declaration in syntax.tree(file.file).decls {
		start, end := syntax.extent_of(declaration)
		if start <= search.offset && search.offset < end {
			syntax.walk_with_bodies(&visitor, file.file, declaration, bodies_of(file.package_))
		}
	}
	for condition in search.conditions {
		if !is_settled(c, dead, symbol.scope, condition) {
			return false
		}
	}
	return true
}

@(private = "file")
is_fixed_by_the_target :: proc(c: ^Program, name: string) -> bool {
	switch name {
	case "true", "false", "ODIN_OS", "ODIN_OS_STRING", "ODIN_ARCH", "ODIN_ARCH_STRING", "ODIN_ENDIAN", "ODIN_ENDIAN_STRING", "ODIN_VENDOR", "ODIN_ROOT", "ODIN_DEFAULT_CALLING_CONVENTION":
		return true
	case "ODIN_DEBUG":
		return has_check_flag(c, "-debug")
	case "ODIN_DISABLE_ASSERT":
		return has_check_flag(c, "-disable-assert")
	case "ODIN_NO_BOUNDS_CHECK":
		return has_check_flag(c, "-no-bounds-check")
	case "ODIN_NO_TYPE_ASSERT":
		return has_check_flag(c, "-no-type-assert")
	}
	return false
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
