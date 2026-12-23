package formatting

import "../../format"
import "../../lsp"
import "../../request"
import "../../syntax"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.formatting_provider = true
		capabilities.range_formatting_provider = true
		capabilities.on_type_formatting_provider = lsp.On_Type_Formatting_Options{"\n", MORE_TRIGGERS}
	},
}

@(private = "file")
MORE_TRIGGERS := []string{"}", ";"}

@(private)
METHODS := []request.Method {
	request.method("textDocument/formatting", format_document),
	request.method("textDocument/rangeFormatting", format_selection),
	request.method("textDocument/onTypeFormatting", format_after_typing),
}

@(private)
format_document :: proc(ctx: ^request.Context, params: lsp.Document_Formatting_Params) -> []lsp.Text_Edit {
	return in_client_encoding(ctx, format.edits_of(ctx.file.text, ctx.view.settings.style, known_about(ctx.file), context.temp_allocator))
}

@(private)
format_selection :: proc(ctx: ^request.Context, params: lsp.Document_Range_Formatting_Params) -> []lsp.Text_Edit {
	selection := format.Range{request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)}
	if selection.end < selection.start {
		return nil
	}
	return in_client_encoding(ctx, format.edits_in(ctx.file.text, selection, ctx.view.settings.style, known_about(ctx.file), context.temp_allocator))
}

@(private)
format_after_typing :: proc(ctx: ^request.Context, params: lsp.Document_On_Type_Formatting_Params) -> []lsp.Text_Edit {
	if len(params.character) != 1 {
		return nil
	}
	offset := request.offset_at(ctx, params.position)
	edits := format.edits_after_typing(ctx.file.text, params.character[0], offset, ctx.view.settings.style, known_about(ctx.file), context.temp_allocator)
	return in_client_encoding(ctx, edits)
}

@(private)
known_about :: proc(file: ^syntax.File) -> format.Known {
	errors := syntax.errors(file)
	offsets := make([]int, len(errors))
	for error, i in errors {
		offsets[i] = error.offset
	}
	return {tree = syntax.tree(file), error_offsets = offsets}
}

@(private)
in_client_encoding :: proc(ctx: ^request.Context, edits: []format.Edit) -> []lsp.Text_Edit {
	converted := make([]lsp.Text_Edit, len(edits))
	for edit, i in edits {
		converted[i] = {request.range_of(ctx, ctx.file, edit.start, edit.end), edit.new_text}
	}
	return converted
}
