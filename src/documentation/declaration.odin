package documentation

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:strings"

declaration_of :: proc(session: ^sema.Session, symbol: ^sema.Symbol, allocator := context.allocator) -> string {
	if symbol.node == nil {
		return ""
	}
	b := strings.builder_make(allocator)
	#partial switch node in symbol.node.derived {
	case ^ast.Value_Decl:
		write_value(&b, symbol, node)
	}
	return strings.to_string(b)
}

@(private = "file")
write_value :: proc(b: ^strings.Builder, symbol: ^sema.Symbol, node: ^ast.Value_Decl) {
	strings.write_string(b, symbol.name)
	if node.is_mutable || symbol.index >= len(node.values) {
		return
	}
	strings.write_string(b, " :: ")
	value := node.values[symbol.index]
	if literal, is_procedure := value.derived.(^ast.Proc_Lit); is_procedure {
		strings.write_string(b, source_between(symbol.file, value.pos.offset, end_of_signature(literal)))
		return
	}
	strings.write_string(b, source_between(symbol.file, value.pos.offset, value.end.offset))
}

@(private = "file")
end_of_signature :: proc(literal: ^ast.Proc_Lit) -> int {
	return literal.body.pos.offset if literal.body != nil else literal.end.offset
}

@(private)
source_between :: proc(file: ^syntax.File, start, end: int) -> string {
	return strings.trim_space(file.text[start:end])
}
