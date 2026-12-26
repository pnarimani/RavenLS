package completion

import "../../sema"
import "../../syntax"
import "../../trace"
import "core:odin/ast"
import "core:strings"

@(private)
offer_members :: proc(c: ^Completer) {
	trace.zone("completion: offer members")
	receiver := find_receiver(c)
	if receiver == nil {
		return
	}
	c.purpose = slot_before(c, receiver.pos.offset)
	c.expected = sema.expected_type_at(c.session, c.ctx.file, receiver.pos.offset) if c.purpose != .Type && c.purpose != .Statement else nil
	operand, _ := sema.operand_between(c.session, c.ctx.file, receiver.pos.offset, receiver.end.offset)
	#partial switch operand.mode {
	case .Import:
		offer_names_in_package(c, operand.symbol.imported)
	case .Type:
		offer_members_of_type(c, operand.type)
	case .Value, .Variable, .Constant:
		offer_members_of_value(c, operand.type)
		offer_methods(c, receiver)
	case .Invalid:
		if ident, is_ident := receiver.derived.(^ast.Ident); is_ident && c.slot == .Member {
			offer_names_of_missing_package(c, ident)
		}
	}
}

@(private = "file")
find_receiver :: proc(c: ^Completer) -> ^ast.Expr {
	dot := c.lexemes[len(c.lexemes) - 1].start
	#reverse for node in syntax.path_at(c.ctx.file, dot, context.temp_allocator) {
		#partial switch selector in node.derived {
		case ^ast.Selector_Expr:
			if selector.op.pos.offset == dot {
				return selector.expr
			}
		case ^ast.Type_Assertion:
			if selector.expr != nil && selector.expr.end.offset == dot {
				return selector.expr
			}
		}
	}
	return nil
}

@(private = "file")
offer_names_in_package :: proc(c: ^Completer, package_: ^sema.Package) {
	trace.zone("completion: offer names in package")
	for symbol in sema.names_in_package(c.session, package_, context.temp_allocator) {
		if _, is_match := score_of(c, symbol.name); !is_match {
			continue
		}
		sema.type_of(c.session, symbol)
		if fits_slot(c, symbol) && symbol.kind != .Library {
			offer(c, {label = symbol.name, kind = kind_of(symbol), symbol = symbol}, bonus_of_type(c, symbol))
		}
	}
}

@(private = "file")
offer_members_of_type :: proc(c: ^Completer, type: ^sema.Type) {
	trace.zone("completion: offer members of type")
	for value, i in enum_values_of(type) {
		offer(c, {label = value.name, kind = .Enum_Member, symbol = value, order = i32(i)})
	}
	for member in sema.members_of(c.session, type, context.temp_allocator) {
		if member.method_name != "" && sema.is_class_method(member.symbol) {
			offer(c, {label = member.method_name, kind = .Method, symbol = member.symbol})
		}
	}
}

@(private)
enum_values_of :: proc(type: ^sema.Type) -> []^sema.Symbol {
	base := sema.base_type(type)
	if base == nil {
		return nil
	}
	#partial switch variant in base.variant {
	case sema.Enum:
		return variant.values
	case sema.Bit_Set:
		return enum_values_of(variant.element)
	}
	return nil
}

@(private = "file")
offer_members_of_value :: proc(c: ^Completer, type: ^sema.Type) {
	trace.zone("completion: offer members of value")
	has_no_components := lacks_components(type)
	for member, i in sema.members_of(c.session, type, context.temp_allocator) {
		symbol := member.symbol
		is_method := member.method_name != ""
		switch {
		case .Enum_Value in symbol.flags, is_method && sema.is_class_method(symbol), has_no_components && symbol.ident == nil:
			continue
		case c.slot == .Method && !is_method && !is_procedure(sema.type_of(c.session, symbol)):
			continue
		}
		offer(c, {
			label  = member.method_name if is_method else symbol.name,
			kind   = .Method if is_method else .Field,
			symbol = symbol,
			order  = i32(i),
		}, bonus_of_type(c, symbol))
	}
	if c.slot == .Member {
		offer_swizzles(c, type)
		offer_variants(c, type)
	}
}

@(private = "file")
lacks_components :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return true
	}
	#partial switch variant in base.variant {
	case sema.Basic:
		return .Complex in variant.families
	case sema.Array:
		return variant.is_simd
	}
	return false
}

@(private)
is_procedure :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	_, is_procedure := base.variant.(sema.Procedure)
	return is_procedure
}

@(private = "file")
SWIZZLES_LAST :: 1_000

@(private = "file")
offer_swizzles :: proc(c: ^Completer, type: ^sema.Type) {
	base := sema.base_type(type)
	if base == nil {
		return
	}
	if pointer, is_pointer := base.variant.(sema.Pointer); is_pointer {
		base = sema.base_type(pointer.element)
	}
	if base == nil {
		return
	}
	array, is_array := base.variant.(sema.Array)
	if !is_array || array.is_simd || array.count < 2 || array.count > 4 {
		return
	}
	for letters in ([]string{"xyzw", "rgba"}) {
		available := letters[:array.count]
		if len(c.prefix) == 0 {
			for length in 2 ..= int(array.count) {
				offer(c, {label = available[:length], kind = .Field, order = SWIZZLES_LAST})
			}
			continue
		}
		if len(c.prefix) > 4 || strings.trim_left(c.prefix, available) != "" {
			continue
		}
		offer_longer_swizzles(c, c.prefix, available)
	}
}

@(private = "file")
offer_longer_swizzles :: proc(c: ^Completer, typed, available: string) {
	if len(typed) > 1 {
		offer(c, {label = typed, kind = .Field, order = SWIZZLES_LAST})
	}
	if len(typed) == 4 {
		return
	}
	for i in 0 ..< len(available) {
		offer_longer_swizzles(c, strings.concatenate({typed, available[i:i + 1]}), available)
	}
}

@(private = "file")
offer_variants :: proc(c: ^Completer, type: ^sema.Type) {
	variants := sema.variants_in(c.session, type)
	if len(variants) == 1 {
		offer(c, {label = "?", kind = .Operator})
	}
	for variant, i in variants {
		if !is_nameable(variant) {
			continue
		}
		name := type_in_code(c, variant)
		offer(c, {label = strings.concatenate({"(", name, ")"}), kind = .Struct, order = i32(i)})
	}
}
