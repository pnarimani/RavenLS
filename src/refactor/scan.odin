package refactor

import "../sema"
import "../syntax"
import "../usages"
import "core:odin/ast"
import "core:slice"

Name :: struct {
	using usage: usages.Usage,
	target:      sema.Target,
	has_target:  bool,
	is_local:    bool,
}

Scan :: struct {
	session:     ^sema.Session,
	file:        ^syntax.File,
	declaration: ^ast.Node,
	start, end:  int,
	names:       []Name,
	changes:     [dynamic]Change,
	escaped:     map[int]bool,
	first_change: First_Change,
}

scan :: proc(session: ^sema.Session, file: ^syntax.File, offset: int) -> (found: ^Scan, ok: bool) {
	declaration := declaration_at(file, offset) or_return
	start, end := syntax.extent_of(declaration)
	if kept := (^Scan)(sema.kept_at(session, file, start)); kept != nil {
		return kept, true
	}
	found = new(Scan)
	found.session, found.file, found.declaration = session, file, declaration
	found.start, found.end = start, end
	collect_names(found)
	collect_changes(found)
	if !sema.is_cut_off(session) {
		sema.keep_at(session, file, start, found)
	}
	return found, true
}

declaration_at :: proc(file: ^syntax.File, offset: int) -> (declaration: ^ast.Node, ok: bool) {
	return declaration_among(syntax.tree(file).decls[:], offset)
}

@(private = "file")
declaration_among :: proc(statements: []^ast.Stmt, offset: int) -> (declaration: ^ast.Node, ok: bool) {
	for statement in statements {
		start, end := syntax.extent_of(statement)
		if offset < start || offset > end {
			continue
		}
		#partial switch node in statement.derived {
		case ^ast.When_Stmt:
			for branch in ([]^ast.Stmt{node.body, node.else_stmt}) {
				if branch == nil {
					continue
				}
				if block, is_block := branch.derived.(^ast.Block_Stmt); is_block {
					declaration_among(block.stmts, offset) or_continue
					return declaration_among(block.stmts, offset)
				}
				declaration_among({branch}, offset) or_continue
				return declaration_among({branch}, offset)
			}
		case ^ast.Foreign_Block_Decl:
			if block, is_block := node.body.derived.(^ast.Block_Stmt); is_block {
				if found, is_found := declaration_among(block.stmts, offset); is_found {
					return found, true
				}
			}
		}
		return statement, true
	}
	return
}

@(private = "file")
collect_names :: proc(found: ^Scan) {
	Offsets :: struct {
		text:    string,
		offsets: [dynamic]int,
	}
	collected := Offsets{found.file.text, make([dynamic]int)}
	visitor := ast.Visitor {
		data = &collected,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if ident, is_ident := node.derived.(^ast.Ident); is_ident && ident.name != "" && ident.name != "_" {
				collected := (^Offsets)(visitor.data)
				append(&collected.offsets, ident.pos.offset)
			}
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, found.file, found.declaration, sema.bodies_in(found.session, found.file))
	slice.sort(collected.offsets[:])
	occurrences := sema.occurrences_at(found.session, found.file, slice.unique(collected.offsets[:]))
	found.names = make([]Name, len(occurrences))
	for occurrence, i in occurrences {
		name := &found.names[i]
		name.usage = usages.usage_of(found.session, found.file, occurrence)
		name.target, name.has_target = sema.target_of(found.session, occurrence.written)
		name.is_local = name.has_target && name.target.path == found.file.path && found.start <= name.target.offset && name.target.offset < found.end
	}
}

@(private)
name_index :: proc(found: ^Scan, start: int) -> (index: int, ok: bool) {
	return slice.binary_search_by(found.names, start, proc(name: Name, start: int) -> slice.Ordering {
		return slice.cmp(name.start, start)
	})
}

name_at :: proc(found: ^Scan, start: int) -> ^Name {
	index, ok := name_index(found, start)
	return &found.names[index] if ok else nil
}

names_within :: proc(found: ^Scan, start, end: int) -> []Name {
	first, _ := name_index(found, start)
	last, _ := name_index(found, end)
	return found.names[first:max(first, last)]
}

is_member :: proc(name: ^Name) -> bool {
	if len(name.path) < 2 {
		return false
	}
	node := name.path[len(name.path) - 1]
	#partial switch parent in name.path[len(name.path) - 2].derived {
	case ^ast.Selector_Expr:
		return parent.field == node
	case ^ast.Implicit_Selector_Expr:
		return true
	case ^ast.Field_Value:
		return parent.field == node && (name.role == .Field_Name || name.role == .Argument_Name)
	case ^ast.Call_Expr:
		if callee, is_ident := parent.expr.derived.(^ast.Ident); is_ident && callee.name == "offset_of" {
			return len(parent.args) == 2 && parent.args[1] == node
		}
	}
	return false
}

Ranged_Name :: struct {
	name:               string,
	symbol:             ^sema.Symbol,
	target:             sema.Target,
	is_local:           bool,
	is_declared_inside: bool,
	is_used_after:      bool,
	roles:              bit_set[usages.Role],
	uses:               [dynamic]^Name,
}

names_in_range :: proc(found: ^Scan, start, end: int) -> []Ranged_Name {
	ranged := make([dynamic]Ranged_Name)
	places := make(map[sema.Target]int, context.temp_allocator)
	for &name in names_within(found, start, end) {
		if !name.has_target || is_member(&name) {
			continue
		}
		at, is_known := places[name.target]
		if !is_known {
			at = len(ranged)
			places[name.target] = at
			append(&ranged, Ranged_Name {
				name               = found.file.text[name.start:name.end],
				symbol             = name.written,
				target             = name.target,
				is_local           = name.is_local,
				is_declared_inside = name.target.path == found.file.path && start <= name.target.offset && name.target.offset < end,
				uses               = make([dynamic]^Name),
			})
		}
		ranged[at].roles += {name.role}
		append(&ranged[at].uses, &name)
	}
	loop_start, loop_end := outermost_loop_around(found, start, end)
	for &name in found.names {
		is_later := name.start >= end || loop_start <= name.start && name.start < start
		if !is_later || !name.has_target {
			continue
		}
		if at, is_known := places[name.target]; is_known {
			entry := &ranged[at]
			is_again := name.start < start && loop_start <= entry.target.offset && entry.target.offset < loop_end
			entry.is_used_after ||= !is_again
		}
	}
	return ranged[:]
}

@(private = "file")
outermost_loop_around :: proc(found: ^Scan, start, end: int) -> (loop_start, loop_end: int) {
	path := sema.path_in(found.session, found.file, start, context.temp_allocator)
	for node in path {
		#partial switch _ in node.derived {
		case ^ast.For_Stmt, ^ast.Range_Stmt:
			first, last := syntax.extent_of(node)
			if first < start && end <= last {
				return first, last
			}
		}
	}
	return start, start
}
