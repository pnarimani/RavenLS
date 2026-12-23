package hover

import "../../documentation"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "core:odin/ast"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.hover_provider = true
	},
}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/hover", explain)}

@(private)
Subject :: struct {
	ctx:    ^request.Context,
	offset: int,
	path:   []^ast.Node,
	symbol: ^sema.Symbol,
	call:   sema.Call,
}

@(private = "file")
explain :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Hover) {
	subject := Subject {
		ctx    = ctx,
		offset = request.offset_at(ctx, params.position),
	}
	subject.path = syntax.path_at(ctx.file, subject.offset)
	subject.symbol = sema.symbol_at(&ctx.resolver, ctx.file, subject.offset)
	if subject.symbol == nil {
		return nil
	}
	sheet: Sheet
	explain_symbol(&sheet, &subject)
	return lsp.Hover{contents = render(sheet, documentation.preferred_markup(ctx.client.capabilities.text_document.hover.content_format))}
}
