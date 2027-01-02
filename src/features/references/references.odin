package references

import "../../lsp"
import "../../request"
import "../../usages"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.references_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/references", find_references, speed = .Large, follows = .Branch)}

@(private)
Answer :: struct {
	using found:          request.Location_Answer,
	includes_declaration: bool,
}

@(private = "file")
add_location :: proc(usage: ^usages.Usage, answer: ^Answer) {
	is_declaration := usage.role == .Declaration || usage.role == .Package_Clause
	if !is_declaration || answer.includes_declaration {
		request.add_to_answer(&answer.found, usage.file, usage.start, usage.end)
	}
}

@(private)
find_references :: proc(ctx: ^request.Context, params: lsp.Reference_Params) -> []lsp.Location {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	subject, is_found := usages.subject_at(&search, ctx.file, request.offset_at(ctx, params.position))
	if !is_found {
		return {}
	}
	if subject.reach != .File && !(request.need_index(ctx) && request.take_turn(ctx)) {
		return {}
	}
	answer := Answer {
		found = {ctx = ctx, locations = make([dynamic]lsp.Location), token = params.partial_result_token},
		includes_declaration = params.ctx.include_declaration,
	}
	usages.visit(&search, &subject, &answer, add_location)
	usages.visit_collections_outside(&search, &subject, &answer, add_location)
	return request.finish_answer(&answer.found)
}
