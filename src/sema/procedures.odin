package sema

import "../syntax"
import "core:odin/ast"

resolve_between :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> (completed: bool) {
	_, completed = visit_range(session, file, start, end)
	return
}

callees_of :: proc(session: ^Session, file: ^syntax.File, call: ^ast.Call_Expr) -> (callees: []Candidate, group: ^Symbol) {
	in_program := file_in_program(program_of(session), file)
	if in_program == nil {
		return
	}
	resolution, is_resolved := in_program.package_.calls[call]
	if !is_resolved || resolution.outcome == .None || len(resolution.candidates) == 0 {
		return
	}
	count := 1
	if resolution.outcome == .Ambiguous {
		best := resolution.candidates[0]
		for count < len(resolution.candidates) && resolution.candidates[count].fit == best.fit && resolution.candidates[count].suitability == best.suitability {
			count += 1
		}
	}
	return resolution.candidates[:count], unaliased(resolution.group)
}

procedure_symbol :: proc(session: ^Session, symbol: ^Symbol) -> ^Symbol {
	target := unaliased(symbol)
	return target if target != nil && target.kind == .Procedure else nil
}

literal_of :: proc(symbol: ^Symbol) -> ^ast.Proc_Lit {
	declaration, is_declaration := node_as(symbol.node, ^ast.Value_Decl)
	if !is_declaration || symbol.index >= len(declaration.values) {
		return nil
	}
	literal, _ := node_as(ast.unparen_expr(declaration.values[symbol.index]), ^ast.Proc_Lit)
	return literal
}

builtin_of :: proc(symbol: ^Symbol) -> Builtin {
	target := unaliased(symbol)
	return target.builtin if target != nil else .None
}

is_on_the_stack :: proc(symbol: ^Symbol) -> bool {
	if symbol == nil || symbol.kind != .Variable && symbol.kind != .Parameter {
		return false
	}
	return symbol.scope != nil && symbol.scope.kind != .File && is_out_of_reach(symbol)
}

is_shared_variable :: proc(symbol: ^Symbol) -> bool {
	return symbol != nil && symbol.kind == .Variable && !is_on_the_stack(symbol)
}

carries_memory :: proc(session: ^Session, type: ^Type) -> bool {
	return is_carrying_memory(program_of(session), type, 0)
}

@(private = "file")
is_carrying_memory :: proc(c: ^Program, type: ^Type, depth: int) -> bool {
	base := base_type(type)
	if base == nil || depth > MAX_USING_DEPTH {
		return false
	}
	#partial switch &variant in base.variant {
	case Basic:
		#partial switch variant.kind {
		case .Rawptr, .String, .Cstring, .String16, .Cstring16, .Any:
			return true
		}
	case Pointer, Multi_Pointer, Soa_Pointer, Slice, Dynamic_Array, Map, Generic:
		return true
	case Soa:
		return variant.kind == .Slice || variant.kind == .Dynamic || is_carrying_memory(c, variant.element, depth + 1)
	case Array:
		return is_carrying_memory(c, variant.element, depth + 1)
	case Enumerated_Array:
		return is_carrying_memory(c, variant.element, depth + 1)
	case Fixed_Dynamic_Array:
		return is_carrying_memory(c, variant.element, depth + 1)
	case Struct:
		for field in variant.fields {
			if is_carrying_memory(c, type_of_symbol(c, field), depth + 1) {
				return true
			}
		}
	case Union:
		for member in variants_of(c, &variant) {
			if is_carrying_memory(c, member, depth + 1) {
				return true
			}
		}
	}
	return false
}
