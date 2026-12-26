package sema

import "../syntax"
import "../trace"
import "core:odin/ast"
import "core:strings"

Site :: struct {
	file:       ^syntax.File,
	start, end: int,
}

Origin :: enum u8 {
	Local,
	Using,
	File,
	Package,
	Universe,
}

Visible_Name :: struct {
	symbol: ^Symbol,
	origin: Origin,
}

Member :: struct {
	symbol:      ^Symbol,
	path:        []^Symbol,
	method_name: string,
}

Call :: struct {
	node:         ^ast.Call_Expr,
	group:        ^Symbol,
	candidates:   []Candidate,
	argument:     int,
	outcome:      Outcome,
	has_receiver: bool,
}

Name :: struct {
	start, end: int,
	symbol:     ^Symbol,
}

symbol_at :: proc(session: ^Session, file: ^syntax.File, offset: int) -> ^Symbol {
	trace.zone("sema: symbol at", file.path)
	place, is_found := visit_place(session, file, offset)
	if !is_found {
		return nil
	}
	ident := syntax.ident_of_path(place.path)
	if ident == nil {
		return import_at(place.v.c, place.file, offset)
	}
	return symbol_of_node(place.v.c, place.file, ident)
}

meanings_at :: proc(session: ^Session, file: ^syntax.File, offset: int, allocator := context.allocator) -> []^Symbol {
	trace.zone("sema: meanings at", file.path)
	symbol := symbol_at(session, file, offset)
	if symbol == nil {
		return nil
	}
	meanings := make([dynamic]^Symbol, allocator)
	if symbol.kind == .Group {
		for candidate in equally_good_candidates(session, file, offset) {
			append(&meanings, candidate.symbol)
		}
	}
	if len(meanings) == 0 {
		append(&meanings, symbol)
	}
	return meanings[:]
}

type_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> ^Type {
	finding, is_found := finding_between(session, file, start, end)
	if !is_found {
		return nil
	}
	if tuple := finding.type; finding.mode == .Optional_Ok || tuple != nil {
		return single_value(session.program, operand_of_finding(finding)).type
	}
	return finding.type
}

operand_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> (operand: Operand, ok: bool) {
	finding := finding_between(session, file, start, end) or_return
	return single_value(session.program, operand_of_finding(finding)), true
}

value_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> Value {
	finding, is_found := finding_between(session, file, start, end)
	return operand_of_finding(finding).value if is_found else nil
}

value_count_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> int {
	finding, is_found := finding_between(session, file, start, end)
	if !is_found {
		return 1
	}
	if finding.mode == .No_Value {
		return 0
	}
	if tuple, is_tuple := exact_variant(finding.type, Tuple); is_tuple && finding.mode == .Value {
		return len(tuple.types)
	}
	return 1
}

expected_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> ^Type {
	finding, is_found := finding_between(session, file, start, end)
	return finding.expected if is_found else nil
}

type_of :: proc(session: ^Session, symbol: ^Symbol) -> ^Type {
	return type_of_symbol(program_of(session), symbol) if symbol != nil else nil
}

is_passed_by_reference :: proc(session: ^Session, symbol: ^Symbol) -> bool {
	c := program_of(session)
	size, ok := size_of_type(c, type_of_symbol(c, symbol))
	return ok && size > 2 * size_of(rawptr)
}

procedures_of :: proc(session: ^Session, group: ^Symbol, allocator := context.allocator) -> []^Symbol {
	members := make([dynamic]^Symbol, allocator)
	collect_members(program_of(session), group, &members, 0)
	return members[:]
}

unroll_tail_type :: proc(session: ^Session) -> ^Type {
	return intrinsics_type(program_of(session), "Unroll_Tail")
}

expected_type_at :: proc(session: ^Session, file: ^syntax.File, offset: int) -> ^Type {
	trace.zone("sema: expected type at", file.path)
	place, is_found := visit_place(session, file, offset)
	if !is_found {
		return nil
	}
	c := place.v.c
	c.owner = place.file.package_
	#reverse for node, i in place.path {
		inner := place.path[i + 1] if i + 1 < len(place.path) else nil
		if expected, is_decided := expected_inside(c, &place, node, inner, offset); is_decided {
			return expected
		}
		if finding, is_known := place.file.package_.memo[node]; is_known && finding.expected != nil {
			return finding.expected
		}
	}
	return nil
}

visible_names :: proc(session: ^Session, file: ^syntax.File, offset: int, allocator := context.allocator) -> []Visible_Name {
	trace.zone("sema: visible names", file.path)
	place, is_found := visit_place(session, file, offset)
	if !is_found {
		return nil
	}
	c := place.v.c
	names := Name_Collector {
		seen  = make(map[string]bool, context.temp_allocator),
		names = make([dynamic]Visible_Name, allocator),
	}
	is_outside := false
	inner: ^Scope
	for scope := place.v.innermost; scope != nil && scope.kind != .File; inner, scope = scope, scope.parent {
		c.owner = scope.owner
		#reverse for symbol in scope.symbols {
			if symbol.kind != .Label && symbol.kind != .Field && is_visible_at(symbol.visible_from, offset) && !((is_outside || encloses_signature(scope, inner)) && is_out_of_reach(symbol)) {
				collect_name(&names, symbol, .Local)
			}
		}
		for used in scope.usings {
			if is_visible_at(used.visible_from, offset) {
				collect_used(c, &names, scope, used, is_outside)
			}
		}
		is_outside ||= leaves_procedure(scope, inner, offset)
	}
	collect_file_names(c, &names, place.file)
	for _, symbol in c.universe {
		collect_name(&names, symbol, .Universe)
	}
	for &runtime_file in runtime_package(c).files {
		for declaration, i in runtime_file.table.all {
			if declaration.is_builtin && runtime_file.is_built && is_active(c, &runtime_file, declaration.condition) {
				collect_name(&names, symbol_of_declaration(c, &runtime_file, i), .Universe)
			}
		}
	}
	trace.note("sema: names found", len(names.names))
	return names.names[:]
}

members_of :: proc(session: ^Session, type: ^Type, allocator := context.allocator) -> []Member {
	trace.zone("sema: members of type")
	c := program_of(session)
	if type == nil {
		return nil
	}
	members := make([dynamic]Member, allocator)
	seen := make(map[string]bool, context.temp_allocator)
	level := make([dynamic]Member, context.temp_allocator)
	append(&level, Member{})
	methods := make([dynamic]Member, context.temp_allocator)
	components := make([dynamic]Member, context.temp_allocator)
	visited := make([dynamic]^Type, context.temp_allocator)
	for _ in 0 ..= MAX_USING_DEPTH {
		next := make([dynamic]Member, context.temp_allocator)
		for outer in level {
			inner_type := type if outer.symbol == nil else type_of_symbol(c, outer.symbol)
			path := outer.path if outer.symbol == nil else extended_path(outer, allocator)
			for method in methods_of(c, inner_type) {
				append(&methods, Member{method.symbol, path, method.name})
			}
			for field in fields_of(c, dereferenced(inner_type)) {
				if field.name != "_" && field.name not_in seen {
					seen[field.name] = true
					append(&members, Member{symbol = field, path = path})
				}
				if .Using not_in field.flags {
					continue
				}
				if used_type := type_of_symbol(c, field); is_first_visit(&visited, used_type) {
					used := Member{symbol = field, path = path}
					append(&next, used)
					collect_components(c, used_type, &components, extended_path(used, allocator))
				}
			}
		}
		if len(next) == 0 {
			break
		}
		level = next
	}
	if enumeration := variant_of(type, Enum); enumeration != nil {
		for value in enumeration.values {
			append(&members, Member{symbol = value})
		}
	}
	collect_components(c, type, &members, nil)
	for component in components {
		if component.symbol.name not_in seen {
			seen[component.symbol.name] = true
			append(&members, component)
		}
	}
	for method in methods {
		if method.method_name not_in seen {
			seen[method.method_name] = true
			append(&members, method)
		}
	}
	return members[:]
}

Agreement :: enum u8 {
	None,
	Converted,
	Same,
}

agreement_of :: proc(session: ^Session, symbol: ^Symbol, target: ^Type) -> Agreement {
	c := program_of(session)
	type := type_of_symbol(c, symbol)
	if type == nil || !is_known(target) || is_basic(target, .Any) || is_generic(target) {
		return .None
	}
	#partial switch symbol.kind {
	case .Procedure:
		procedure := variant_of(type, Procedure)
		if procedure == nil || is(target, Procedure) {
			break
		}
		results := result_types_of(c, procedure)
		return agreement_of_value(c, results[0], target) if len(results) > 0 else .None
	case .Type:
		return .Same if are_identical(c, type, target) else .None
	case .Constant, .Variable, .Parameter, .Field:
	case:
		return .None
	}
	return agreement_of_value(c, type, target, symbol.value)
}

@(private = "file")
agreement_of_value :: proc(c: ^Program, type, target: ^Type, value: Value = nil) -> Agreement {
	if !is_known(type) || is_generic(type) {
		return .None
	}
	switch distance := distance_to(c, {mode = .Constant if value != nil else .Value, type = type, value = value}, target); distance {
	case 0, 1:
		return .Same
	case 2 ..< UNKNOWN_DISTANCE:
		return .Converted
	}
	return .None
}

is_same_type :: proc(session: ^Session, a, b: ^Type) -> bool {
	return is_known(a) && is_known(b) && are_identical(program_of(session), a, b)
}

variants_in :: proc(session: ^Session, type: ^Type) -> []^Type {
	found := variant_of(type, Union)
	return variants_of(program_of(session), found) if found != nil else nil
}

attribute_of :: proc(symbol: ^Symbol, name: string) -> (value: ^ast.Expr, is_set: bool) {
	declaration := node_as(symbol.node, ^ast.Value_Decl) or_return
	return attribute_value(declaration.attributes[:], name)
}

runs_later :: proc(session: ^Session, symbol: ^Symbol) -> bool {
	target := unaliased(symbol)
	if target == nil {
		return false
	}
	if target.kind != .Group {
		return is_deferred(target)
	}
	members := make([dynamic]^Symbol, context.temp_allocator)
	collect_members(program_of(session), target, &members, 0)
	for member in members {
		if is_deferred(member) {
			return true
		}
	}
	return false
}

@(private = "file")
is_deferred :: proc(symbol: ^Symbol) -> bool {
	for name in DEFERRED_ATTRIBUTES {
		if _, is_set := attribute_of(symbol, name); is_set {
			return true
		}
	}
	return false
}

@(private = "file", rodata)
DEFERRED_ATTRIBUTES := []string{"deferred_in", "deferred_in_by_ptr", "deferred_in_out", "deferred_in_out_by_ptr", "deferred_none", "deferred_out", "deferred_out_by_ptr"}

is_class_method :: proc(symbol: ^Symbol) -> bool {
	value, is_set := attribute_of(symbol, "objc_is_class_method")
	ident := ident_of(value) or_else nil
	return is_set && (ident == nil || ident.name != "false")
}

package_in :: proc(session: ^Session, directory: string) -> ^Package {
	c := program_of(session)
	package_ := package_at(c, directory)
	load_package(c, package_)
	return package_
}

is_declared_in :: proc(session: ^Session, directory, name: string) -> bool {
	c := program_of(session)
	return find_package_symbol(c, package_at(c, directory), name) != nil
}

names_in_package :: proc(session: ^Session, package_: ^Package, allocator := context.allocator) -> []^Symbol {
	trace.zone("sema: names in package")
	c := program_of(session)
	if package_ == nil {
		return nil
	}
	load_package(c, package_)
	names := make([dynamic]^Symbol, allocator)
	is_documentation := is_intrinsics(c, package_)
	for &file in package_.files {
		if !file.is_built && !is_documentation {
			continue
		}
		for declaration, i in file.table.all {
			if declaration.visibility == .Public && declaration.name != "_" && is_active(c, &file, declaration.condition) {
				append(&names, symbol_of_declaration(c, &file, i))
			}
		}
	}
	return names[:]
}

declaration_of :: proc(session: ^Session, symbol: ^Symbol) -> (site: Site, ok: bool) {
	trace.zone("sema: declaration of symbol")
	if symbol == nil {
		return
	}
	if symbol.file != nil && symbol.ident != nil {
		return {symbol.file, symbol.ident.pos.offset, symbol.ident.end.offset}, true
	}
	if symbol.file != nil && symbol.node != nil {
		node, is_import := symbol.node.derived.(^ast.Import_Decl)
		if is_import {
			token := node.name if node.name.text != "" else node.relpath
			return {symbol.file, token.pos.offset, token.pos.offset + len(token.text)}, true
		}
		return
	}
	c := program_of(session)
	documented := find_package_symbol(c, builtin_package(c), symbol.name)
	if documented == nil || documented == symbol || documented.ident == nil {
		return
	}
	return {documented.file, documented.ident.pos.offset, documented.ident.end.offset}, true
}

files_in_package :: proc(session: ^Session, package_: ^Package, allocator := context.allocator) -> []^syntax.File {
	if package_ == nil {
		return nil
	}
	load_package(program_of(session), package_)
	files := make([]^syntax.File, len(package_.files), allocator)
	for file, i in package_.files {
		files[i] = file.file
	}
	return files
}

package_site :: proc(session: ^Session, package_: ^Package) -> (site: Site, ok: bool) {
	if package_ == nil {
		return
	}
	c := program_of(session)
	load_package(c, package_)
	if len(package_.files) == 0 {
		return
	}
	file := package_.files[0].file
	tree := syntax.tree(file)
	name_start := tree.pkg_token.pos.offset + strings.index(file.text[tree.pkg_token.pos.offset:], tree.pkg_name)
	return {file, name_start, name_start + len(tree.pkg_name)}, true
}

call_at :: proc(session: ^Session, file: ^syntax.File, offset: int) -> Call {
	place, is_found := visit_place(session, file, offset)
	if !is_found {
		return {}
	}
	#reverse for node in place.path {
		call, is_call := node.derived.(^ast.Call_Expr)
		if !is_call || offset <= call.open.offset {
			continue
		}
		resolution, is_resolved := place.file.package_.calls[call]
		if !is_resolved {
			return {node = call, argument = argument_at(call, file.text, offset)}
		}
		return {call, resolution.group, resolution.candidates, argument_at(call, file.text, offset), resolution.outcome, passes_receiver(place.file.package_, call)}
	}
	return {}
}

group_at :: proc(session: ^Session, file: ^syntax.File, offset: int) -> ^Symbol {
	place, is_found := visit_place(session, file, offset)
	return group_of_path(place.file, place.path) if is_found else nil
}

@(private)
group_of_path :: proc(file: ^Package_File, path: []^ast.Node) -> ^Symbol {
	if syntax.ident_of_path(path) == nil {
		return nil
	}
	callee := path[len(path) - 1]
	#reverse for node in path[:len(path) - 1] {
		#partial switch parent in node.derived {
		case ^ast.Selector_Expr:
			if parent.field != callee {
				return nil
			}
			callee = parent
		case ^ast.Paren_Expr:
			callee = parent
		case ^ast.Call_Expr:
			resolution, is_resolved := file.package_.calls[parent]
			return resolution.group if is_resolved && parent.expr == callee else nil
		case ^ast.Selector_Call_Expr:
			resolution, is_resolved := file.package_.calls[parent.call]
			return resolution.group if is_resolved && parent.expr == callee else nil
		case:
			return nil
		}
	}
	return nil
}

names_in :: proc(session: ^Session, file: ^syntax.File, allocator := context.allocator) -> []Name {
	trace.zone("sema: names in file", file.path)
	c := program_of(session)
	in_program := file_in_program(c, file)
	if in_program == nil {
		return nil
	}
	c.owner = in_program.package_
	visit := Visit{c = c, span = EVERYTHING}
	visit_declarations(&visit, in_program, syntax.tree(file).decls[:])
	if c.is_aborted {
		return nil
	}

	Collected :: struct {
		c:     ^Program,
		file:  ^Package_File,
		names: [dynamic]Name,
	}
	collected := Collected{c, in_program, make([dynamic]Name, allocator)}
	for declaration, i in in_program.table.all {
		if node, is_import := declaration.node.derived.(^ast.Import_Decl); is_import && node.name.text != "" {
			start := node.name.pos.offset
			append(&collected.names, Name{start, start + len(node.name.text), symbol_of_declaration(c, in_program, i)})
		}
	}
	visitor := ast.Visitor {
		data = &collected,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if ident, is_ident := node.derived.(^ast.Ident); is_ident {
				collected := (^Collected)(visitor.data)
				append(&collected.names, Name{ident.pos.offset, ident.end.offset, symbol_of_node(collected.c, collected.file, ident)})
			}
			return visitor
		},
	}
	for declaration in syntax.tree(file).decls {
		syntax.walk_with_bodies(&visitor, file, declaration, bodies_of(in_program.package_))
	}
	return collected.names[:]
}

text_of_origin :: proc(origin: Origin) -> string {
	switch origin {
	case .Local:
		return "Local"
	case .Using:
		return "Using"
	case .File:
		return "File"
	case .Package:
		return "Package"
	case .Universe:
		return "Universe"
	}
	return ""
}

bodies_in :: proc(session: ^Session, file: ^syntax.File) -> syntax.Body_Finder {
	in_program := file_in_program(program_of(session), file)
	return bodies_of(in_program.package_) if in_program != nil else syntax.PARSE_AGAIN
}

path_in :: proc(session: ^Session, file: ^syntax.File, offset: int, allocator := context.allocator) -> []^ast.Node {
	return syntax.path_at(file, offset, allocator, bodies_in(session, file))
}

@(private = "file")
equally_good_candidates :: proc(session: ^Session, file: ^syntax.File, offset: int) -> []Candidate {
	package_ := file_in_program(session.program, file).package_
	path := syntax.path_at(file, offset, context.temp_allocator, bodies_of(package_))
	#reverse for node in path {
		call := node_as(node, ^ast.Call_Expr) or_continue
		resolution, is_resolved := package_.calls[call]
		if !is_resolved || offset > call.open.offset || resolution.outcome != .Ambiguous {
			return nil
		}
		count := 0
		for candidate in resolution.candidates {
			if candidate.fit != resolution.candidates[0].fit || candidate.suitability != resolution.candidates[0].suitability {
				break
			}
			count += 1
		}
		return resolution.candidates[:count]
	}
	return nil
}

@(private)
Place :: struct {
	v:    Visit,
	file: ^Package_File,
	path: []^ast.Node,
}

@(private)
visited_path :: proc(session: ^Session, file: ^syntax.File, offset: int) -> (c: ^Program, in_program: ^Package_File, path: []^ast.Node, ok: bool) {
	place := visit_place(session, file, offset) or_return
	return place.v.c, place.file, place.path, true
}

@(private)
visit_place :: proc(session: ^Session, file: ^syntax.File, offset: int) -> (place: Place, ok: bool) {
	return visit_range(session, file, offset, offset)
}

@(private)
visit_range :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> (place: Place, ok: bool) {
	trace.zone("sema: visit range", file.path)
	c := program_of(session)
	place.file = file_in_program(c, file)
	if place.file == nil || is_cancelled(c) {
		return
	}
	c.owner = place.file.package_
	place.v = {c = c, span = {start, end}, innermost = place.file.scope}
	trace.begin("sema: visit declarations")
	visit_declarations(&place.v, place.file, syntax.tree(file).decls[:])
	trace.end()
	place.path = syntax.path_at(file, start, context.temp_allocator, bodies_of(place.file.package_))
	return place, !c.is_aborted
}

@(private = "file")
finding_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> (finding: ^Finding, ok: bool) {
	place := visit_range(session, file, start, end) or_return
	for node in place.path {
		if node.pos.offset != start || node.end.offset != end {
			continue
		}
		if known, is_known := place.file.package_.memo[node]; is_known {
			return known, true
		}
	}
	return
}

@(private)
symbol_of_node :: proc(c: ^Program, file: ^Package_File, node: ^ast.Node) -> ^Symbol {
	finding := file.package_.memo[node]
	return finding.symbol if finding != nil else nil
}

@(private = "file")
import_at :: proc(c: ^Program, file: ^Package_File, offset: int) -> ^Symbol {
	for declaration, i in file.table.all {
		if node, is_import := declaration.node.derived.(^ast.Import_Decl); is_import && node.import_tok.pos.offset < offset && offset <= node.end.offset {
			return symbol_of_declaration(c, file, i)
		}
	}
	return nil
}

@(private)
passes_receiver :: proc(package_: ^Package, call: ^ast.Call_Expr) -> bool {
	selector, is_selector := node_as(call.expr, ^ast.Selector_Expr)
	if !is_selector || selector.op.kind != .Arrow_Right {
		return false
	}
	receiver := package_.memo[selector.expr]
	return receiver != nil && receiver.mode != .Type
}

argument_at :: proc(call: ^ast.Call_Expr, text: string, offset: int) -> int {
	index := 0
	for argument in call.args {
		if argument.end.offset < offset && strings.index_byte(text[argument.end.offset:min(offset, len(text))], ',') >= 0 {
			index += 1
		}
	}
	return index
}

@(private = "file")
expected_inside :: proc(c: ^Program, place: ^Place, node, inner: ^ast.Node, offset: int) -> (expected: ^Type, is_decided: bool) {
	package_ := place.file.package_
	text := place.file.file.text
	#partial switch value in node.derived {
	case ^ast.Call_Expr:
		if offset <= value.open.offset {
			return
		}
		index := argument_at(value, text, offset)
		name: string
		if pair, is_pair := node_as(value.args[index] if index < len(value.args) else nil, ^ast.Field_Value); is_pair && offset > pair.sep.offset {
			ident, _ := pair.field.derived.(^ast.Ident)
			name = ident.name if ident != nil else ""
		}
		return expected_argument(c, package_, value, index + int(passes_receiver(package_, value)), name), true
	case ^ast.Comp_Lit:
		if offset <= value.open.offset {
			return
		}
		literal := package_.memo[value]
		if literal == nil {
			return
		}
		type := literal.type
		if pair, is_pair := node_as(inner, ^ast.Field_Value); is_pair {
			ident, is_ident := pair.field.derived.(^ast.Ident)
			field := find_field(c, type, ident.name) if is_ident else nil
			return type_of_symbol(c, field) if field != nil else element_of(type), true
		}
		index := 0
		for element in value.elems {
			index += int(element.end.offset < offset)
		}
		fields := fields_of(c, type)
		if len(fields) > 0 {
			return type_of_symbol(c, fields[index]) if index < len(fields) else nil, true
		}
		return element_of(type), true
	case ^ast.Return_Stmt:
		types: []^Type
		if place.v.innermost != nil {
			if procedure := variant_of(place.v.innermost.procedure, Procedure); procedure != nil {
				types = result_types_of(c, procedure)
			}
		}
		index := 0
		for result in value.results {
			index += int(result.end.offset < offset)
		}
		return types[index] if index < len(types) else nil, true
	case ^ast.Assign_Stmt:
		if offset > value.op.pos.offset && len(value.lhs) > 0 {
			index := 0
			for given in value.rhs {
				index += int(given.end.offset < offset)
			}
			return type_of_node(c, place, value.lhs[min(index, len(value.lhs) - 1)]), true
		}
	case ^ast.Value_Decl:
		if value.type != nil && offset > value.type.end.offset {
			return type_of_node(c, place, value.type), true
		}
	case ^ast.Binary_Expr:
		if offset > value.op.pos.offset {
			return type_of_node(c, place, value.left), true
		}
	case ^ast.Switch_Stmt:
		if value.cond != nil && offset > value.cond.end.offset {
			return type_of_node(c, place, value.cond), true
		}
	case ^ast.Case_Clause:
		if offset > value.terminator.pos.offset {
			return nil, true
		}
	case ^ast.Block_Stmt:
		if _, is_clause := node_as(inner, ^ast.Case_Clause); is_clause {
			return
		}
		#reverse for statement in value.stmts {
			if statement.end.offset <= offset {
				is_same_line := strings.trim_left(text[statement.end.offset:offset], " \t") == ""
				if !is_same_line {
					return nil, true
				}
				return expected_inside(c, place, statement, nil, offset)
			}
		}
		return nil, true
	case ^ast.Proc_Lit, ^ast.Struct_Type:
		return nil, true
	}
	return
}

@(private = "file")
type_of_node :: proc(c: ^Program, place: ^Place, expression: ^ast.Expr) -> ^Type {
	return default_type(recorded_type(c, place.v.innermost, expression))
}

@(private = "file")
expected_argument :: proc(c: ^Program, package_: ^Package, call: ^ast.Call_Expr, index: int, name: string) -> ^Type {
	resolution, is_resolved := package_.calls[call]
	if !is_resolved {
		return nil
	}
	expected: ^Type
	for candidate in resolution.candidates {
		if candidate.suitability == .Mismatch && len(resolution.candidates) > 1 {
			continue
		}
		procedure := variant_of(candidate.type, Procedure)
		if procedure == nil || len(procedure.parameters) == 0 {
			continue
		}
		position := min(index, len(procedure.parameters) - 1)
		is_beyond := index > position
		if name != "" {
			is_beyond = true
			for parameter, i in procedure.parameters {
				if parameter.name == name {
					position, is_beyond = i, false
				}
			}
		}
		parameter := procedure.parameters[position]
		if is_beyond && (name != "" || .Variadic not_in parameter.flags) {
			continue
		}
		type := type_of_symbol(c, parameter)
		if .Variadic in parameter.flags {
			type = element_of(type)
		}
		if expected != nil && !are_identical(c, expected, type) {
			return nil
		}
		expected = type
	}
	return expected
}

@(private = "file")
Name_Collector :: struct {
	seen:  map[string]bool,
	names: [dynamic]Visible_Name,
}

@(private = "file")
collect_name :: proc(names: ^Name_Collector, symbol: ^Symbol, origin: Origin) {
	if symbol.name == "_" || symbol.name == "" || symbol.name in names.seen {
		return
	}
	names.seen[symbol.name] = true
	append(&names.names, Visible_Name{symbol, origin})
}

@(private = "file")
collect_used :: proc(c: ^Program, names: ^Name_Collector, scope: ^Scope, used: Used_Members, is_outside: bool) {
	type: ^Type
	if used.symbol != nil {
		type = type_of_symbol(c, used.symbol)
	} else {
		operand := check_value(c, scope, used.expression)
		if operand.mode == .Import && operand.symbol.imported != nil {
			for symbol in names_in_package(c.session, operand.symbol.imported, context.temp_allocator) {
				collect_name(names, symbol, .Using)
			}
			return
		}
		type = operand.type
	}
	hides_fields := is_outside && !is_global(c, scope, used)
	for member in members_of(c.session, type, context.temp_allocator) {
		if hides_fields && member.symbol.kind == .Field {
			continue
		}
		collect_name(names, member.symbol, .Using)
	}
}

@(private = "file")
collect_file_names :: proc(c: ^Program, names: ^Name_Collector, current: ^Package_File) {
	for declaration, i in current.table.all {
		if declaration.visibility == .File && is_active(c, current, declaration.condition) {
			collect_name(names, symbol_of_declaration(c, current, i), .File)
		}
	}
	for &file in current.package_.files {
		if !file.is_built {
			continue
		}
		for declaration, i in file.table.all {
			if declaration.visibility != .File && is_active(c, &file, declaration.condition) {
				collect_name(names, symbol_of_declaration(c, &file, i), .Package)
			}
		}
	}
}

@(private = "file")
extended_path :: proc(member: Member, allocator := context.allocator) -> []^Symbol {
	path := make([]^Symbol, len(member.path) + 1, allocator)
	copy(path, member.path)
	path[len(member.path)] = member.symbol
	return path
}

@(private = "file")
collect_components :: proc(c: ^Program, type: ^Type, members: ^[dynamic]Member, path: []^Symbol) {
	for name in ([]string{"x", "y", "z", "w", "r", "g", "b", "a", "xyz", "allocator", "data", "id"}) {
		if component := find_component(c, type, name); component != nil {
			append(members, Member{symbol = component, path = path})
		}
	}
}

@(private)
Method :: struct {
	name:   string,
	symbol: ^Symbol,
}

@(private)
find_method :: proc(c: ^Program, type: ^Type, name: string) -> ^Symbol {
	visited := make([dynamic]^Type, context.temp_allocator)
	return find_method_once(c, type, name, 0, &visited)
}

@(private = "file")
find_method_once :: proc(c: ^Program, type: ^Type, name: string, depth: int, visited: ^[dynamic]^Type) -> ^Symbol {
	if depth > MAX_USING_DEPTH {
		return nil
	}
	receiver := dereferenced(type)
	for method in methods_of(c, receiver) {
		if method.name == name {
			return method.symbol
		}
	}
	for field in fields_of(c, receiver) {
		if .Using not_in field.flags {
			continue
		}
		if used := type_of_symbol(c, field); is_first_visit(visited, used) {
			if found := find_method_once(c, used, name, depth + 1, visited); found != nil {
				return found
			}
		}
	}
	return nil
}

@(private)
methods_of :: proc(c: ^Program, type: ^Type) -> []Method {
	named, is_named := exact_variant(dereferenced(type), Named)
	if !is_named || named.origin == nil || named.origin.package_ == nil {
		return nil
	}
	package_ := named.origin.package_
	if !package_.knows_methods {
		collect_methods(package_)
	}
	methods := make([dynamic]Method, context.temp_allocator)
	for place in package_.methods[named.origin.name] {
		method := place.file.table.methods[place.index]
		if is_active(c, place.file, place.file.table.all[method.declaration].condition) {
			append(&methods, Method{method.name, symbol_of_declaration(c, place.file, method.declaration)})
		}
	}
	return methods[:]
}

@(private = "file")
collect_methods :: proc(package_: ^Package) {
	package_.knows_methods = true
	for &file in package_.files {
		if !file.is_built {
			continue
		}
		for method, i in file.table.methods {
			places := &package_.methods[method.receiver]
			if places == nil {
				package_.methods[method.receiver] = make([dynamic]Method_Place, package_.allocator)
				places = &package_.methods[method.receiver]
			}
			append(places, Method_Place{&file, i})
		}
	}
}
