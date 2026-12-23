package highlight

import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.document_highlight_provider = true
	},
}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/documentHighlight", find_highlights)}

@(private = "file")
find_highlights :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Document_Highlight {
	session := &ctx.resolver
	file := ctx.file
	offset := request.offset_at(ctx, params.position)
	target, symbol := declaration_at(session, file, offset)
	if target == {} {
		return nil
	}
	ident := syntax.ident_at(file, offset)
	name := ident.name if ident != nil else symbol.name

	highlights := make([dynamic]lsp.Document_Highlight)
	is_value := is_value_kind(symbol.kind) && .Enum_Value not_in symbol.flags
	for start := next_occurrence(file.text, name, 0); start >= 0; start = next_occurrence(file.text, name, start + len(name)) {
		found, _ := declaration_at(session, file, start)
		if found != target {
			continue
		}
		is_declaration := target.file == file && target.start <= start && start < target.end
		path := syntax.path_at(file, start, context.temp_allocator)
		if !is_declaration && syntax.ident_of_path(path) == nil {
			continue
		}
		kind := lsp.Document_Highlight_Kind.Text
		if is_value {
			kind = .Write if is_declaration || is_written(path) else .Read
		}
		append(&highlights, lsp.Document_Highlight{request.range_of(ctx, file, start, start + len(name)), kind})
	}
	return highlights[:]
}

@(private = "file")
declaration_at :: proc(session: ^sema.Session, file: ^syntax.File, offset: int) -> (sema.Site, ^sema.Symbol) {
	symbol := sema.group_at(session, file, offset)
	if symbol == nil {
		symbol = sema.symbol_at(session, file, offset)
	}
	site, _ := sema.declaration_of(session, symbol)
	return site, symbol
}

@(private = "file")
is_value_kind :: proc(kind: sema.Symbol_Kind) -> bool {
	#partial switch kind {
	case .Variable, .Parameter, .Field, .Constant:
		return true
	}
	return false
}

@(private = "file")
next_occurrence :: proc(text, name: string, from: int) -> int {
	start := from
	for start < len(text) {
		found := strings.index(text[start:], name)
		if found < 0 {
			return -1
		}
		start += found
		end := start + len(name)
		if (start == 0 || !is_letter(text[start - 1])) && (end == len(text) || !is_letter(text[end])) {
			return start
		}
		start = end
	}
	return -1
}

@(private = "file")
is_letter :: proc(letter: byte) -> bool {
	switch letter {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return true
	}
	return false
}

@(private = "file")
is_written :: proc(path: []^ast.Node) -> bool {
	inner := path[len(path) - 1]
	#reverse for node in path[:len(path) - 1] {
		#partial switch parent in node.derived {
		case ^ast.Selector_Expr:
			if parent.field != inner {
				return false
			}
		case ^ast.Index_Expr:
			if parent.expr != inner {
				return false
			}
		case ^ast.Paren_Expr:
		case ^ast.Unary_Expr:
			return parent.op.kind == .And
		case ^ast.Field_Value:
			return parent.field == inner
		case ^ast.Assign_Stmt:
			for target in parent.lhs {
				if target == inner {
					return true
				}
			}
			return false
		case ^ast.Range_Stmt:
			for value in parent.vals {
				if value == inner {
					return true
				}
			}
			return false
		case:
			return false
		}
		inner = node
	}
	return false
}
