package semantic_tokens

import "../../lsp"
import "../../request"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		understood := client.capabilities.text_document.semantic_tokens
		legend := legend_for(understood.token_types, understood.token_modifiers, context.temp_allocator)
		if len(legend.types) == 0 {
			return
		}
		options := lsp.Semantic_Tokens_Options {
			legend = {token_types = legend.types, token_modifiers = legend.modifiers},
			range  = lsp.offers(understood.requests.range),
		}
		if lsp.offers(understood.requests.full) {
			options.full = lsp.Semantic_Tokens_Full{lsp.option_of(understood.requests.full, "delta")}
		}
		capabilities.semantic_tokens_provider = options
	},
}

@(private = "file")
METHODS := []request.Method {
	request.method("textDocument/semanticTokens/full", all_tokens, speed = .Slow, follows = .File, replaces = true),
	request.method("textDocument/semanticTokens/full/delta", changed_tokens, speed = .Slow, follows = .File, replaces = true),
	request.method("textDocument/semanticTokens/range", tokens_of_range, follows = .File, replaces = true),
}

@(private = "file")
all_tokens :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> lsp.Semantic_Tokens {
	if !request.take_turn(ctx, .Decoration) {
		return {}
	}
	data := data_between(ctx, 0, len(ctx.file.text))
	return {request.remember_tokens(ctx, params.text_document.uri, data), data}
}

@(private = "file")
changed_tokens :: proc(ctx: ^request.Context, params: lsp.Semantic_Tokens_Delta_Params) -> lsp.Semantic_Tokens_Answer {
	if !request.take_turn(ctx, .Decoration) {
		return nil
	}
	previous, is_known := request.recall_tokens(ctx, params.text_document.uri, params.previous_result_id)
	data := data_between(ctx, 0, len(ctx.file.text))
	if request.is_cancelled(ctx) {
		return nil
	}
	result_id := request.remember_tokens(ctx, params.text_document.uri, data)
	if !is_known {
		return lsp.Semantic_Tokens{result_id, data}
	}
	return lsp.Semantic_Tokens_Delta{result_id, edits_between(previous, data)}
}

@(private = "file")
tokens_of_range :: proc(ctx: ^request.Context, params: lsp.Semantic_Tokens_Range_Params) -> lsp.Semantic_Tokens {
	if !request.take_turn(ctx, .Decoration) {
		return {}
	}
	start := request.offset_at(ctx, params.range.start)
	end := max(start, request.offset_at(ctx, params.range.end))
	return {data = data_between(ctx, start, end)}
}

@(private = "file")
data_between :: proc(ctx: ^request.Context, start, end: int) -> []u32 {
	tokens := tokens_of_every_branch(ctx, start, end)
	understood := ctx.client.capabilities.text_document.semantic_tokens
	legend := legend_for(understood.token_types, understood.token_modifiers)
	return encode(ctx, legend, tokens)
}
