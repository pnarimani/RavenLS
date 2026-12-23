package request

import "../index"
import "../lsp"

symbol_kind_of :: proc(kind: index.Kind) -> lsp.Symbol_Kind {
	switch kind {
	case .Procedure, .Procedure_Group:
		return .Function
	case .Struct, .Union, .Bit_Field:
		return .Struct
	case .Enum, .Bit_Set:
		return .Enum
	case .Type:
		return .Class
	case .Alias, .Constant:
		return .Constant
	case .Variable:
		return .Variable
	case .Foreign_Library:
		return .Module
	}
	return .Variable
}
