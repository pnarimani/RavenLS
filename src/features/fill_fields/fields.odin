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
	return {session, file, literal, missing[:]}, len(missing) > 0
}

@(private = "file")
literal_at :: proc(file: ^syntax.File, offset: int) -> ^ast.Comp_Lit {
	path := syntax.path_at(file, offset)
	#reverse for node, i in path {
		#partial switch found in node.derived {
		case ^ast.Comp_Lit:
			return found if are_blocks_closed(file, path[:i]) else nil
		case ^ast.Block_Stmt:
			return nil
		}
	}
	return nil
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
