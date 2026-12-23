package hover

import "../../documentation"
import "../../lsp"
import "../../request"
import "../../sema"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.hover_provider = true
	},
}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/hover", explain)}

@(private = "file")
explain :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Hover) {
	session := &ctx.resolver
	symbol := sema.symbol_at(session, ctx.file, request.offset_at(ctx, params.position))
	if symbol == nil {
		return nil
	}
	sheet := Sheet {
		code = documentation.declaration_of(session, symbol),
		text = documentation.comment_of(symbol),
	}
	return lsp.Hover{contents = render(sheet, markup_for(ctx.client))}
}

@(private = "file")
markup_for :: proc(client: ^lsp.Client) -> string {
	return documentation.preferred_markup(client.capabilities.text_document.hover.content_format)
}
