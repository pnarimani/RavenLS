package document_symbols

import "../../index"
import "../../lsp"
import "../../request"
import "../../syntax"
import "core:odin/ast"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.document_symbol_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/documentSymbol", list_symbols)}

@(private)
Symbols :: [dynamic]lsp.Document_Symbol

@(private)
list_symbols :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []lsp.Document_Symbol {
	symbols := make(Symbols)
	for statement in syntax.tree(ctx.file).decls {
		if request.is_cancelled(ctx) {
			return nil
		}
		add_statement(ctx, &symbols, statement)
	}
	return symbols[:]
}

@(private)
add_statement :: proc(ctx: ^request.Context, symbols: ^Symbols, statement: ^ast.Stmt) {
	#partial switch node in statement.derived {
	case ^ast.Value_Decl:
		add_values(ctx, symbols, node)
	}
}

@(private)
add_values :: proc(ctx: ^request.Context, symbols: ^Symbols, node: ^ast.Value_Decl) {
	code := ctx.file.text
	for name, i in node.names {
		value := node.values[i] if i < len(node.values) else nil
		symbol: lsp.Document_Symbol
		if node.is_mutable || value == nil {
			symbol.kind = .Variable
			symbol.detail = index.typed_value(code, node.type, value, " = ")
		} else {
			reading := index.read_value(code, value)
			symbol.kind = request.symbol_kind_of(reading.kind)
			symbol.detail = reading.signature
		}
		add_named(ctx, symbols, symbol, name, node)
	}
}

@(private)
add_named :: proc(ctx: ^request.Context, symbols: ^Symbols, symbol: lsp.Document_Symbol, name: ^ast.Expr, whole: ^ast.Node) {
	ident, is_ident := name.derived.(^ast.Ident)
	if !is_ident || ident.name == "" || ident.name == "_" {
		return
	}
	symbol := symbol
	symbol.name = ident.name
	symbol.range = request.range_of(ctx, ctx.file, syntax.first_offset(whole), syntax.last_offset(whole))
	symbol.selection_range = request.range_of(ctx, ctx.file, ident.pos.offset, ident.pos.offset + len(ident.name))
	append(symbols, symbol)
}
