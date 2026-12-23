package hover

import "../../documentation"
import "../../lsp"
import "../../request"
import "../../sema"
import "core:strings"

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
	code := documentation.declaration_of(session, symbol)
	return lsp.Hover{contents = {lsp.MARKDOWN, strings.concatenate({"```odin\n", code, "\n```"})}}
}
