package readonly_pointers

import "../../callers"
import "../../pointer_parameters"
import "../../refactor"
import "../../sema"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private)
change_declaration :: proc(change: ^Change, work: ^callers.File_Work, declaration: callers.Found_Declaration) {
	procedure := declaration.procedure
	offset := procedure.name.pos.offset
	if problem, is_refused := callers.declaration_problem(procedure, declaration.path).?; is_refused {
		callers.refuse_declaration(change, work, offset, problem)
		return
	}
	if change.at >= len(procedure.parameters) || procedure.parameters[change.at].name != change.name {
		callers.refuse_declaration(change, work, offset, fmt.aprintf("another variant of '%s' has other parameters", procedure.name.name))
		return
	}
	parameter := procedure.parameters[change.at]
	name := callers.identifier_of(parameter.ident)
	pointer, is_pointer := parameter.field.type.derived.(^ast.Pointer_Type)
	if name == nil || !is_pointer || parameter.field.flags != {} {
		callers.refuse_declaration(change, work, offset, fmt.aprintf("'%s' is declared in a way that cannot be changed", change.name))
		return
	}
	uses, is_only_read := pointer_parameters.read_only_uses(work.session, work.file, procedure.literal, name)
	if !is_only_read {
		callers.refuse_declaration(change, work, name.pos.offset, fmt.aprintf("'%s' needs to be a pointer", change.name))
		return
	}
	if written, is_writing := write_elsewhere(work, procedure); is_writing {
		callers.refuse_declaration(change, work, written, "the procedure writes to something that the argument could be")
		return
	}
	change_type(change, work, parameter, pointer)
	for use in uses {
		#reverse for node in use.path[:len(use.path) - 1] {
			if _, is_paren := node.derived.(^ast.Paren_Expr); is_paren {
				continue
			}
			if dereference, is_dereference := node.derived.(^ast.Deref_Expr); is_dereference {
				refactor.replace(&change.plan, work.file, dereference.op.pos.offset, dereference.op.pos.offset + 1, "")
			}
			break
		}
	}
}

@(private = "file")
change_type :: proc(change: ^Change, work: ^callers.File_Work, parameter: callers.Parameter, pointer: ^ast.Pointer_Type) {
	code := work.file.text
	field := parameter.field
	if len(field.names) == 1 {
		refactor.replace(&change.plan, work.file, field.type.pos.offset, pointer.elem.pos.offset, "")
		return
	}
	pointed := code[field.type.pos.offset:field.type.end.offset]
	value := code[pointer.elem.pos.offset:pointer.elem.end.offset]
	written := strings.builder_make()
	for expression, i in field.names {
		start, end := syntax.extent_of(expression)
		strings.write_string(&written, code[start:end])
		is_last_of_type := i + 1 == len(field.names) || i + 1 == parameter.name_at || i == parameter.name_at
		if !is_last_of_type {
			strings.write_string(&written, ", ")
			continue
		}
		fmt.sbprintf(&written, ": %s", value if i == parameter.name_at else pointed)
		if i + 1 < len(field.names) {
			strings.write_string(&written, ", ")
		}
	}
	first, _ := syntax.extent_of(field.names[0])
	refactor.replace(&change.plan, work.file, first, field.type.end.offset, strings.to_string(written))
}

@(private = "file")
Writes :: struct {
	work:   ^callers.File_Work,
	offset: int,
	found:  bool,
}

@(private = "file")
write_elsewhere :: proc(work: ^callers.File_Work, procedure: callers.Procedure) -> (offset: int, ok: bool) {
	first, last := syntax.extent_of(procedure.declaration)
	if !sema.resolve_between(work.session, work.file, first, last) {
		return first, true
	}
	writes := Writes{work = work}
	visitor := ast.Visitor {
		data = &writes,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			writes := (^Writes)(visitor.data)
			if node == nil || writes.found {
				return nil
			}
			#partial switch statement in node.derived {
			case ^ast.Assign_Stmt:
				for target in statement.lhs {
					note_write(writes, target)
				}
			case ^ast.Unary_Expr:
				if statement.op.kind == .And {
					note_write(writes, statement.expr)
				}
			case ^ast.Range_Stmt:
				for value in statement.vals {
					if value != nil && is_reference(value) {
						note_write(writes, statement.expr)
					}
				}
			case ^ast.Type_Switch_Stmt:
				if tag, is_assignment := statement.tag.derived.(^ast.Assign_Stmt); is_assignment && is_reference(tag.lhs[0]) {
					note_write(writes, tag.rhs[0])
				}
				ast.walk(visitor, statement.body)
				return nil
			}
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, work.file, procedure.literal, sema.bodies_in(work.session, work.file))
	return writes.offset, writes.found
}

@(private = "file")
is_reference :: proc(name: ^ast.Expr) -> bool {
	unary, is_unary := name.derived.(^ast.Unary_Expr)
	return is_unary && unary.op.kind == .And
}

@(private = "file")
note_write :: proc(writes: ^Writes, target: ^ast.Expr) {
	#partial switch node in ast.unparen_expr(target).derived {
	case ^ast.Comp_Lit:
		return
	case ^ast.Ident:
		if node.name == "_" {
			return
		}
	}
	storage := sema.storage_of(writes.work.session, writes.work.file, target)
	is_global := storage.holder != nil && storage.holder.scope != nil && storage.holder.scope.kind == .File
	if storage.is_through || is_global {
		writes.offset, writes.found = target.pos.offset, true
	}
}
