package completion

import "../../lsp"
import "../../sema"

@(private = "file")
BONUS_OF_ORIGIN := [sema.Origin]i32 {
	.Local    = 60,
	.Using    = 50,
	.File     = 30,
	.Package  = 40,
	.Universe = 0,
}

@(private)
offer_names :: proc(c: ^Completer) {
	c.purpose = c.slot
	for visible in sema.visible_names(c.session, c.ctx.file, c.start, context.temp_allocator) {
		symbol := visible.symbol
		if _, is_match := score_of(c, symbol.name); !is_match || is_being_declared(c, symbol) {
			continue
		}
		sema.type_of(c.session, symbol)
		if !fits_slot(c, symbol) {
			continue
		}
		offer(c, {label = symbol.name, kind = kind_of(symbol), symbol = symbol}, BONUS_OF_ORIGIN[visible.origin])
	}
}

@(private = "file")
is_being_declared :: proc(c: ^Completer, symbol: ^sema.Symbol) -> bool {
	if symbol.file != c.ctx.file || symbol.ident == nil {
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
	if c.purpose == .Type {
		return symbol.kind == .Type || symbol.kind == .Import
	}
	return true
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

@(private = "file")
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
