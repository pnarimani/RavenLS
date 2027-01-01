package references

import "../../lsp"
import "../../request"
import "../../syntax"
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
	ctx:                  ^request.Context,
	includes_declaration: bool,
	locations:            [dynamic]lsp.Location,
	token:                lsp.Request_Id,
	file:                 ^syntax.File,
	has_sent:             bool,
}

@(private)
LOCATIONS_PER_PART :: 200

@(private)
send_part :: proc(answer: ^Answer) {
	if answer.token != nil && len(answer.locations) > 0 {
		request.notify(answer.ctx, lsp.PROGRESS, lsp.Partial_Locations{answer.token, answer.locations[:]})
		clear(&answer.locations)
		answer.has_sent = true
	}
}

@(private = "file")
add_location :: proc(usage: ^usages.Usage, answer: ^Answer) {
	is_declaration := usage.role == .Declaration || usage.role == .Package_Clause
	if is_declaration && !answer.includes_declaration {
		return
	}
	if usage.file != answer.file && (!answer.has_sent || len(answer.locations) >= LOCATIONS_PER_PART) {
		send_part(answer)
	}
	answer.file = usage.file
	append(&answer.locations, request.location_of(answer.ctx, usage.file, usage.start, usage.end))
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
		ctx                  = ctx,
		includes_declaration = params.ctx.include_declaration,
		locations            = make([dynamic]lsp.Location),
		token                = params.partial_result_token,
	}
	usages.visit(&search, &subject, &answer, add_location)
	usages.visit_collections_outside(&search, &subject, &answer, add_location)
	if answer.has_sent {
		send_part(&answer)
	}
	return answer.locations[:]
}
