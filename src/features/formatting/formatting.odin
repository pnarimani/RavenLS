package formatting

import "../../format"
import "../../lsp"
import "../../request"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.formatting_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/formatting", format_document)}

@(private)
format_document :: proc(ctx: ^request.Context, params: lsp.Document_Formatting_Params) -> []lsp.Text_Edit {
	return in_client_encoding(ctx, format.edits_of(ctx.file.text, ctx.view.settings.style))
}

@(private)
in_client_encoding :: proc(ctx: ^request.Context, edits: []format.Edit) -> []lsp.Text_Edit {
	converted := make([]lsp.Text_Edit, len(edits))
	for edit, i in edits {
		converted[i] = {request.range_of(ctx, ctx.file, edit.start, edit.end), edit.new_text}
	}
	return converted
}
