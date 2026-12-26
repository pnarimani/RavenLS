package pointer_parameters

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
Names :: struct {
	name:    string,
	from:    int,
	offsets: [dynamic]int,
}

@(private)
Reading :: struct {
	session: ^sema.Session,
	file:    ^syntax.File,
	bodies:  syntax.Body_Finder,
}

read_only_uses :: proc(session: ^sema.Session, file: ^syntax.File, literal: ^ast.Proc_Lit, name: ^ast.Ident) -> (uses: []sema.Occurrence, is_only_read: bool) {
	reading := Reading{session, file, sema.bodies_in(session, file)}
	declared := sema.occurrences_at(session, file, {name.pos.offset}, context.temp_allocator)
	if len(declared) == 0 || declared[0].symbol == nil {
		return
	}
	parameter := declared[0].symbol
	type := sema.base_type(sema.type_of(session, parameter))
	if type == nil {
		return
	}
	pointer, is_pointer := type.variant.(sema.Pointer)
	if !is_pointer || !can_be_copied(pointer.element) {
		return
	}
	target := sema.target_of(session, parameter, context.temp_allocator) or_return
	offsets := uses_of(&reading, literal, name.name)
	found := sema.occurrences_at(session, file, offsets)
	if len(found) != len(offsets) {
		return
	}
	ours := make([dynamic]sema.Occurrence, 0, len(found))
	for occurrence in found {
		if occurrence.symbol == nil {
			return
		}
		used, _ := sema.target_of(session, occurrence.symbol, context.temp_allocator)
		if used != target {
			continue
		}
		if needs_pointer(&reading, occurrence.path, pointer.element) || stays_referenced(&reading, occurrence.path) {
			return
		}
		append(&ours, occurrence)
	}
	return ours[:], true
}

@(private = "file")
can_be_copied :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case sema.Struct:
		return len(variant.fields) > 0 && (variant.node == nil || !variant.node.is_no_copy)
	case sema.Generic:
		return false
	}
	return true
}

@(private = "file")
uses_of :: proc(search: ^Reading, literal: ^ast.Proc_Lit, name: string) -> []int {
	names := Names{name, literal.body.pos.offset, make([dynamic]int, context.temp_allocator)}
	visitor := ast.Visitor {
		data = &names,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			names := (^Names)(visitor.data)
			#partial switch value in node.derived {
			case ^ast.Ident:
				if value.name == names.name && value.pos.offset >= names.from {
					append(&names.offsets, value.pos.offset)
				}
			case ^ast.Selector_Expr:
				ast.walk(visitor, value.expr)
				return nil
			case ^ast.Field_Value:
				ast.walk(visitor, value.value)
				return nil
			}
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, search.file, literal, search.bodies)
	slice.sort(names.offsets[:])
	return slice.unique(names.offsets[:])
}

@(private = "file")
stays_referenced :: proc(search: ^Reading, path: []^ast.Node) -> bool {
	at := len(path) - 1
	climb: for at > 0 {
		value := path[at]
		#partial switch parent in path[at - 1].derived {
		case ^ast.Paren_Expr, ^ast.Deref_Expr, ^ast.Type_Assertion:
		case ^ast.Selector_Expr:
			if parent.expr != value {
				break climb
			}
		case ^ast.Index_Expr:
			if parent.expr != value {
				break climb
			}
		case ^ast.Matrix_Index_Expr:
			if parent.expr != value {
				break climb
			}
		case:
			break climb
		}
		at -= 1
	}
	if at == 0 || !is_any(sema.expected_of_expression(search.session, search.file, path[at])) {
		return false
	}
	#reverse for node in path[:at] {
		#partial switch parent in node.derived {
		case ^ast.Paren_Expr, ^ast.Field_Value:
		case ^ast.Call_Expr:
			return !only_prints(search, parent)
		case:
			return true
		}
	}
	return true
}

@(private = "file")
is_any :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic := base.variant.(sema.Basic) or_return
	return basic.kind == .Any
}

@(private = "file")
only_prints :: proc(search: ^Reading, call: ^ast.Call_Expr) -> bool {
	candidates, _ := sema.callees_of(search.session, search.file, call)
	for candidate in candidates {
		symbol := sema.procedure_symbol(search.session, candidate.symbol)
		if symbol == nil || symbol.package_ == nil {
			return false
		}
		directory, _ := strings.replace_all(symbol.package_.directory, "\\", "/", context.temp_allocator)
		if !strings.has_suffix(directory, "/core/fmt") && !strings.has_suffix(directory, "/core/log") {
			return false
		}
	}
	return len(candidates) > 0
}

@(private = "file")
needs_pointer :: proc(search: ^Reading, path: []^ast.Node, element: ^sema.Type) -> bool {
	at := len(path) - 1
	for at > 0 {
		if _, is_paren := path[at - 1].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		at -= 1
	}
	if at == 0 {
		return true
	}
	pointer := path[at]
	#partial switch parent in path[at - 1].derived {
	case ^ast.Deref_Expr:
		return changes_value(search, path, at - 1)
	case ^ast.Selector_Expr:
		if parent.expr != pointer || parent.field == nil || parent.op.kind == .Arrow_Right {
			return true
		}
		if sema.field_passes_pointer(search.session, element, parent.field.name) {
			return !is_known(search, parent)
		}
		return changes_value(search, path, at - 1)
	case ^ast.Index_Expr:
		if parent.expr != pointer {
			return true
		}
		if !sema.holds_its_parts(element) {
			return !is_known(search, parent)
		}
		_, is_map := sema.base_type(element).variant.(sema.Map)
		return changes_value(search, path, at - 1, is_map)
	case ^ast.Matrix_Index_Expr:
		return parent.expr != pointer || changes_value(search, path, at - 1)
	case ^ast.Slice_Expr:
		return parent.expr != pointer || sema.holds_its_parts(element)
	case ^ast.Range_Stmt:
		return parent.expr != pointer || changes_by_reference(parent, element)
	case ^ast.Binary_Expr:
		return parent.right != pointer || parent.op.kind != .In && parent.op.kind != .Not_In
	case ^ast.Assign_Stmt:
		return !is_type_switch(path, at - 1) || is_any_by_reference(parent.lhs)
	case ^ast.Call_Expr:
		return !is_length(search, parent, pointer)
	}
	return true
}

@(private = "file")
changes_value :: proc(search: ^Reading, path: []^ast.Node, from: int, is_entry := false) -> bool {
	at := from
	is_entry := is_entry
	walk: for at > 0 {
		value := path[at]
		#partial switch parent in path[at - 1].derived {
		case ^ast.Paren_Expr:
		case ^ast.Selector_Expr:
			if parent.expr != value || parent.op.kind == .Arrow_Right {
				return true
			}
			if sema.holding_of(search.session, search.file, parent, value) == .Elsewhere {
				break walk
			}
		case ^ast.Index_Expr:
			if parent.expr != value {
				break walk
			}
			switch sema.holding_of(search.session, search.file, parent, value) {
			case .Elsewhere:
				break walk
			case .Entry:
				is_entry = true
			case .Inside:
			}
		case ^ast.Matrix_Index_Expr:
			if parent.expr != value {
				break walk
			}
		case ^ast.Type_Assertion:
			if sema.holding_of(search.session, search.file, parent, value) == .Elsewhere {
				break walk
			}
		case ^ast.Slice_Expr:
			if parent.expr != value {
				break walk
			}
			type := sema.type_of_expression(search.session, search.file, value)
			return type == nil || sema.holds_its_parts(type)
		case ^ast.Unary_Expr:
			if parent.op.kind == .And {
				return !is_entry
			}
			break walk
		case ^ast.Assign_Stmt:
			if slice.contains(parent.lhs, cast(^ast.Expr)value) {
				return true
			}
			if is_type_switch(path, at - 1) && is_any_by_reference(parent.lhs) {
				type := sema.base_type(sema.type_of_expression(search.session, search.file, value))
				if type == nil {
					return true
				}
				_, is_pointer := type.variant.(sema.Pointer)
				return !is_pointer
			}
			break walk
		case ^ast.Range_Stmt:
			if parent.expr == value && is_any_by_reference(parent.vals) {
				type := sema.type_of_expression(search.session, search.file, value)
				return type == nil || changes_by_reference(parent, type)
			}
			break walk
		case ^ast.Using_Stmt:
			return true
		case:
			break walk
		}
		at -= 1
	}
	return !is_known(search, path[at])
}

@(private = "file")
is_known :: proc(search: ^Reading, expression: ^ast.Node) -> bool {
	return sema.type_of_expression(search.session, search.file, expression) != nil
}

@(private = "file")
is_any_by_reference :: proc(names: []^ast.Expr) -> bool {
	for name in names {
		if name == nil {
			continue
		}
		if reference, is_unary := name.derived.(^ast.Unary_Expr); is_unary && reference.op.kind == .And {
			return true
		}
	}
	return false
}

@(private = "file")
changes_by_reference :: proc(loop: ^ast.Range_Stmt, type: ^sema.Type) -> bool {
	if !is_any_by_reference(loop.vals) || !sema.holds_its_parts(type) {
		return false
	}
	_, is_map := sema.base_type(type).variant.(sema.Map)
	return !is_map
}

@(private = "file")
is_type_switch :: proc(path: []^ast.Node, at: int) -> bool {
	if at == 0 {
		return false
	}
	_, is_switch := path[at - 1].derived.(^ast.Type_Switch_Stmt)
	return is_switch
}

@(private = "file")
is_length :: proc(search: ^Reading, call: ^ast.Call_Expr, argument: ^ast.Node) -> bool {
	callee, is_named := call.expr.derived.(^ast.Ident)
	if !is_named || (callee.name != "len" && callee.name != "cap") || len(call.args) != 1 || call.args[0] != argument {
		return false
	}
	symbol := sema.symbol_at(search.session, search.file, callee.pos.offset)
	return symbol != nil && symbol.kind == .Builtin
}
