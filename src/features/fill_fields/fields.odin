package fill_fields

import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:slice"

@(private)
Target :: struct {
	session: ^sema.Session,
	file:    ^syntax.File,
	literal: ^ast.Comp_Lit,
	missing: []^sema.Symbol,
	hidden:  Maybe(Hidden),
}

@(private)
literal_to_fill :: proc(session: ^sema.Session, file: ^syntax.File, offset: int) -> (target: Target, ok: bool) {
	literal := literal_at(file, offset)
	if literal == nil || !is_whole(file, literal) {
		return
	}
	operand, _ := sema.operand_between(session, file, literal.pos.offset, literal.end.offset)
	if !takes_named_fields(operand.type) {
		return
	}
	given := make(map[string]bool)
	for element in literal.elems {
		pair := element.derived.(^ast.Field_Value) or_return
		ident := pair.field.derived.(^ast.Ident) or_return
		given[ident.name] = true
	}
	members := sema.members_of(session, operand.type)
	missing := make([dynamic]^sema.Symbol)
	for member in members {
		if member.method_name == "" && len(member.path) == 0 {
			add_missing(&missing, session, members, given, member.symbol, 0)
		}
	}
	if len(missing) > 0 && must_be_constant(file, literal) {
		remove_any(&missing, session)
	}
	return {session = session, file = file, literal = literal, missing = missing[:]}, len(missing) > 0
}

@(private = "file")
must_be_constant :: proc(file: ^syntax.File, literal: ^ast.Comp_Lit) -> bool {
	path := syntax.path_at(file, literal.open.offset)
	is_inside_literal := false
	#reverse for node, i in path {
		#partial switch found in node.derived {
		case ^ast.Comp_Lit:
			is_inside_literal ||= found == literal
		case ^ast.Block_Stmt:
			if is_inside_literal {
				return false
			}
		case ^ast.Field:
			if is_inside_literal {
				return true
			}
		case ^ast.Value_Decl:
			if is_inside_literal {
				return !found.is_mutable || is_kept(found) || !is_in_procedure(path[:i])
			}
		}
	}
	return false
}

@(private = "file")
is_kept :: proc(declaration: ^ast.Value_Decl) -> bool {
	for attribute in declaration.attributes {
		for element in attribute.elems {
			name := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				name = pair.field
			}
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && (ident.name == "static" || ident.name == "thread_local") {
				return true
			}
		}
	}
	return false
}

@(private = "file")
is_in_procedure :: proc(around: []^ast.Node) -> bool {
	for node in around {
		if _, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
			return true
		}
	}
	return false
}

@(private = "file")
remove_any :: proc(missing: ^[dynamic]^sema.Symbol, session: ^sema.Session) {
	#reverse for field, i in missing {
		base := sema.base_type(sema.type_of(session, field))
		if base == nil {
			continue
		}
		if basic, is_basic := base.variant.(sema.Basic); is_basic && basic.kind == .Any {
			ordered_remove(missing, i)
		}
	}
}

@(private = "file")
literal_at :: proc(file: ^syntax.File, offset: int) -> ^ast.Comp_Lit {
	path := syntax.path_at(file, offset)
	ended: ^ast.Comp_Lit
	#reverse for node, i in path {
		#partial switch found in node.derived {
		case ^ast.Comp_Lit:
			if !are_blocks_closed(file, path[:i]) {
				return nil
			}
			if offset <= found.close.offset {
				return found
			}
			if ended == nil {
				ended = found
			}
		case ^ast.Block_Stmt:
			if is_within(found, offset) {
				return ended
			}
		}
	}
	return ended
}

@(private = "file")
is_within :: proc(block: ^ast.Block_Stmt, offset: int) -> bool {
	if block.uses_do {
		return block.open.offset <= offset && offset <= block.close.offset
	}
	return block.open.offset < offset && offset <= block.close.offset
}

@(private = "file")
are_blocks_closed :: proc(file: ^syntax.File, around: []^ast.Node) -> bool {
	for node in around {
		block, is_block := node.derived.(^ast.Block_Stmt)
		if is_block && !block.uses_do && !is_closing_brace(file, block.close.offset) {
			return false
		}
	}
	return true
}

@(private = "file")
is_closing_brace :: proc(file: ^syntax.File, offset: int) -> bool {
	return offset < len(file.text) && file.text[offset] == '}'
}

@(private = "file")
is_whole :: proc(file: ^syntax.File, literal: ^ast.Comp_Lit) -> bool {
	open, close := literal.open.offset, literal.close.offset
	if close <= open || !is_closing_brace(file, close) {
		return false
	}
	for error in syntax.errors(file) {
		if open <= error.offset && error.offset <= close {
			return false
		}
	}
	return true
}

@(private = "file")
takes_named_fields :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case sema.Struct:
		return !variant.is_raw_union
	case sema.Bit_Field:
		return true
	}
	return false
}

@(private = "file")
add_missing :: proc(missing: ^[dynamic]^sema.Symbol, session: ^sema.Session, members: []sema.Member, given: map[string]bool, field: ^sema.Symbol, depth: int) {
	if field.name in given {
		return
	}
	if .Using not_in field.flags || !is_partly_given(members, given, field) {
		append(missing, field)
		return
	}
	if !takes_named_fields(sema.type_of(session, field)) {
		return
	}
	for member in members {
		if member.method_name == "" && len(member.path) == depth + 1 && member.path[depth] == field {
			add_missing(missing, session, members, given, member.symbol, depth + 1)
		}
	}
}

@(private = "file")
is_partly_given :: proc(members: []sema.Member, given: map[string]bool, field: ^sema.Symbol) -> bool {
	for member in members {
		if member.method_name == "" && member.symbol.name in given && slice.contains(member.path, field) {
			return true
		}
	}
	return false
}
