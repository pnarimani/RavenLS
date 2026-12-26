package completion

import "../../lsp"
import "../../request"
import "../../sema"
import "../../workspace"

@(private = "file")
BONUS_OF_ORIGIN := [sema.Origin]i32 {
	.Local    = 60,
	.Using    = 50,
	.File     = 30,
	.Package  = 40,
	.Universe = 0,
}

@(private = "file")
BONUS_OF_AGREEMENT := [sema.Agreement]i32 {
	.None      = 0,
	.Converted = 100,
	.Same      = 200,
}

@(private)
bonus_of_type :: proc(c: ^Completer, symbol: ^sema.Symbol) -> i32 {
	if c.expected == nil || c.slot == .Case && symbol.kind != .Constant {
		return 0
	}
	bonus := BONUS_OF_AGREEMENT[sema.agreement_of(c.session, symbol, c.expected)]
	#partial switch symbol.kind {
	case .Procedure:
		return bonus * 3 / 4
	case .Type:
		return bonus / 2
	}
	return bonus
}

@(private)
offer_names :: proc(c: ^Completer) {
	c.purpose = c.slot
	c.expected = expected_type(c, len(c.lexemes) - 1, c.start) if c.slot != .Type else nil
	offer_expected_values(c, c.start)
	find_visible_names(c)
	for visible in c.visible {
		symbol := visible.symbol
		if _, is_match := score_of(c, symbol.name); !is_match || is_being_declared(c, symbol) || !request.is_symbol_available(c.ctx, symbol, visible.origin == .Local) {
			continue
		}
		sema.type_of(c.session, symbol)
		if !fits_slot(c, symbol) {
			continue
		}
		offer(c, {label = symbol.name, kind = kind_of(symbol), symbol = symbol}, BONUS_OF_ORIGIN[visible.origin] + bonus_of_type(c, symbol))
	}
	offer_gated(c, workspace.directory_of(c.ctx.file.path), BONUS_OF_ORIGIN[.Package])
}

@(private)
offer_gated :: proc(c: ^Completer, directory: string, bonus: i32 = 0) {
	for &declaration in request.gated_declarations(c.ctx, directory, context.temp_allocator) {
		is_offered := false
		for candidate in c.candidates {
			is_offered ||= candidate.label == declaration.name
		}
		if !is_offered {
			offer(c, {label = declaration.name, kind = kind_of_declaration(declaration.kind), declaration = &declaration}, bonus)
		}
	}
}

@(private)
find_visible_names :: proc(c: ^Completer) {
	if c.visible == nil {
		c.visible = sema.visible_names(c.session, c.ctx.file, c.start, context.temp_allocator)
	}
}

@(private = "file")
is_being_declared :: proc(c: ^Completer, symbol: ^sema.Symbol) -> bool {
	if symbol.file != c.ctx.file || symbol.ident == nil || .Polymorphic in symbol.flags {
		return false
	}
	declared := symbol.ident.pos.offset
	if declared == c.start {
		return true
	}
	#partial switch symbol.kind {
	case .Variable:
	case .Constant, .Type, .Procedure, .Group:
		if !is_block(innermost(c).bracket) {
			return false
		}
	case:
		return false
	}
	return declared < c.start && declared >= start_of_statement(c)
}

@(private = "file")
start_of_statement :: proc(c: ^Completer) -> int {
	#reverse for level in c.levels {
		if is_block(level.bracket) {
			return level.statement
		}
	}
	return 0
}

@(private)
fits_slot :: proc(c: ^Completer, symbol: ^sema.Symbol) -> bool {
	#partial switch c.purpose {
	case .Type:
		return symbol.kind == .Type || symbol.kind == .Import
	case .Procedure_Name:
		return symbol.kind == .Procedure || symbol.kind == .Group || symbol.kind == .Import
	}
	return symbol.kind != .Library
}

@(private)
offer_libraries :: proc(c: ^Completer) {
	for visible in sema.visible_names(c.session, c.ctx.file, c.start, context.temp_allocator) {
		if visible.symbol.kind == .Library {
			offer(c, {label = visible.symbol.name, kind = .Module, symbol = visible.symbol})
		}
	}
}

@(private)
kind_of :: proc(symbol: ^sema.Symbol) -> lsp.Completion_Item_Kind {
	switch symbol.kind {
	case .Constant:
		return .Enum_Member if .Enum_Value in symbol.flags else .Constant
	case .Nil:
		return .Constant
	case .Field:
		return .Field
	case .Type:
		return kind_of_type(symbol.type)
	case .Procedure, .Group, .Builtin, .Asm:
		return .Function
	case .Import, .Library:
		return .Module
	case .Label:
		return .Reference
	case .Variable, .Parameter, .Invalid:
	}
	return .Variable
}

@(private)
kind_of_type :: proc(type: ^sema.Type) -> lsp.Completion_Item_Kind {
	base := sema.base_type(type)
	if base == nil {
		return .Class
	}
	#partial switch _ in base.variant {
	case sema.Struct, sema.Union, sema.Bit_Field:
		return .Struct
	case sema.Enum, sema.Bit_Set:
		return .Enum
	case sema.Procedure:
		return .Interface
	}
	return .Class
}
