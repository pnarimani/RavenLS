package pointer_parameters

import "../cancellation"
import "../sema"
import "../syntax"
import "../usages"
import "../workspace"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:slice"

Finding :: struct {
	start, end: int,
	message:    string,
	name:       string,
	procedure:  int,
	parameter:  int,
	index:      int,
}

find :: proc(search: ^usages.Search, file: ^syntax.File, start := 0, end := max(int), stop: ^cancellation.Token = nil) -> []Finding {
	if workspace.is_library(search.view.settings, os.dir(file.path)) {
		return nil
	}
	candidates := candidates_in(usages.session_for(search, file), file, start, end)
	findings := make([dynamic]Finding, 0, len(candidates))
	given := make(map[int]Given)
	for candidate in candidates {
		if stop != nil && cancellation.is_cancelled(stop) {
			return nil
		}
		outside, is_known := given[candidate.procedure]
		if !is_known {
			outside = given_from_outside(search, file, candidate.procedure)
			given[candidate.procedure] = outside
		}
		if !outside.is_fixed && !slice.contains(outside.needed, candidate.index) {
			append(&findings, candidate)
		}
	}
	return findings[:]
}

@(private)
Candidates :: struct {
	using reading: Reading,
	start, end:    int,
	stack:      [dynamic]^ast.Node,
	found:      [dynamic]Finding,
}

@(private = "file")
candidates_in :: proc(session: ^sema.Session, file: ^syntax.File, start, end: int) -> []Finding {
	search := Candidates {
		reading = {session, file, sema.bodies_in(session, file)},
		start   = start,
		end     = end,
		stack   = make([dynamic]^ast.Node),
		found   = make([dynamic]Finding),
	}
	visitor := ast.Visitor {
		data  = &search,
		visit = visit_procedure,
	}
	for declaration in syntax.tree(file).decls {
		first, last := syntax.extent_of(declaration)
		if first <= end && start <= last {
			syntax.walk_with_bodies(&visitor, file, declaration, search.bodies)
		}
	}
	slice.sort_by(search.found[:], proc(a, b: Finding) -> bool {
		return a.start < b.start
	})
	return search.found[:]
}

@(private = "file")
visit_procedure :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	search := (^Candidates)(visitor.data)
	if node == nil {
		pop(&search.stack)
		return nil
	}
	append(&search.stack, node)
	if literal, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
		if declaration, name, is_named := named_procedure(search.stack[:], literal); is_named && keeps_its_own_signature(declaration, literal) {
			judge(search, declaration, literal, name)
		}
	}
	return visitor
}

@(private = "file")
named_procedure :: proc(stack: []^ast.Node, literal: ^ast.Proc_Lit) -> (declaration: ^ast.Value_Decl, name: ^ast.Ident, ok: bool) {
	for node in stack {
		if _, is_foreign := node.derived.(^ast.Foreign_Block_Decl); is_foreign {
			return
		}
	}
	at := len(stack) - 2
	for at >= 0 {
		#partial switch _ in stack[at].derived {
		case ^ast.Paren_Expr, ^ast.Tag_Expr:
			at -= 1
			continue
		}
		break
	}
	if at < 0 {
		return
	}
	declaration = stack[at].derived.(^ast.Value_Decl) or_return
	if declaration.is_mutable || declaration.type != nil {
		return
	}
	for value, i in declaration.values {
		if value.pos.offset <= literal.pos.offset && literal.end.offset <= value.end.offset && i < len(declaration.names) {
			name = declaration.names[i].derived.(^ast.Ident) or_return
			return declaration, name, true
		}
	}
	return
}

@(private)
keeps_its_own_signature :: proc(declaration: ^ast.Value_Decl, literal: ^ast.Proc_Lit) -> bool {
	if literal.body == nil || literal.type == nil || literal.type.params == nil {
		return false
	}
	#partial switch convention in literal.type.calling_convention {
	case string:
		switch convention {
		case "", `"odin"`, `"contextless"`:
		case:
			return false
		}
	case ast.Proc_Calling_Convention_Extra:
		return false
	}
	_, is_fixed := syntax.fixing_attribute(declaration)
	return !is_fixed
}

@(private = "file")
has_syntax_error :: proc(file: ^syntax.File, declaration: ^ast.Value_Decl) -> bool {
	first, last := syntax.extent_of(declaration)
	for error in syntax.errors(file) {
		if first <= error.offset && error.offset <= last + 1 {
			return true
		}
	}
	return false
}

@(private = "file")
judge :: proc(search: ^Candidates, declaration: ^ast.Value_Decl, literal: ^ast.Proc_Lit, procedure: ^ast.Ident) {
	index := -1
	for field in literal.type.params.list {
		index += len(field.names)
		if field.type == nil || field.default_value != nil || .Using in field.flags {
			continue
		}
		pointer, is_pointer := field.type.derived.(^ast.Pointer_Type)
		if !is_pointer || pointer.elem == nil || declares_a_type(pointer.elem) {
			continue
		}
		for expression, i in field.names {
			name, is_named := expression.derived.(^ast.Ident)
			if !is_named || name.name == "_" || name.pos.offset > search.end || field.type.end.offset < search.start {
				continue
			}
			if has_syntax_error(search.file, declaration) {
				return
			}
			if _, is_only_read := read_only_uses(search.session, search.file, literal, name); !is_only_read {
				continue
			}
			element := search.file.text[pointer.elem.pos.offset:pointer.elem.end.offset]
			append(&search.found, Finding {
				start     = name.pos.offset,
				end       = field.type.end.offset if len(field.names) == 1 else name.end.offset,
				message   = fmt.aprintf("'%s' is only read, so it can be passed as '%s'", name.name, element),
				name      = name.name,
				procedure = procedure.pos.offset,
				parameter = name.pos.offset,
				index     = index - len(field.names) + 1 + i,
			})
		}
	}
}

@(private = "file")
declares_a_type :: proc(type: ^ast.Expr) -> (is_declaring: bool) {
	visitor := ast.Visitor {
		data = &is_declaring,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if _, is_poly := node.derived.(^ast.Poly_Type); is_poly {
				(^bool)(visitor.data)^ = true
			}
			return visitor
		},
	}
	ast.walk(&visitor, type)
	return
}
