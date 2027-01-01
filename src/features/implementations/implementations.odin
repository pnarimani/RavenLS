package implementations

import "../../lsp"
import "../../request"
import "../../syntax"
import "../../usages"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.implementation_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/implementation", find_implementations, speed = .Large, follows = .Branch)}

@(private = "file")
add_creation :: proc(file: ^syntax.File, start, end: int, answer: ^request.Location_Answer) {
	request.add_to_answer(answer, file, start, end)
}

@(private)
find_implementations :: proc(ctx: ^request.Context, params: lsp.Implementation_Params) -> []lsp.Location {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	subject, is_found := usages.struct_at(&search, ctx.file, request.offset_at(ctx, params.position))
	if !is_found {
		return {}
	}
	if !usages.is_local(&subject) && !(request.need_index(ctx) && request.take_turn(ctx)) {
		return {}
	}
	answer := request.Location_Answer{ctx = ctx, locations = make([dynamic]lsp.Location), token = params.partial_result_token}
	usages.visit_creations(&search, &subject, &answer, add_creation)
	return request.finish_answer(&answer)
}
