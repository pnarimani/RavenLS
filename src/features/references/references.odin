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
METHODS := []request.Method{request.method("textDocument/references", find_references, speed = .Slow)}

@(private)
Answer :: struct {
	ctx:                  ^request.Context,
	includes_declaration: bool,
	locations:            [dynamic]lsp.Location,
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
	answer := Answer {
		ctx                  = ctx,
		includes_declaration = params.ctx.include_declaration,
		locations            = make([dynamic]lsp.Location),
	}
	usages.visit(&search, &subject, &answer, proc(usage: ^usages.Usage, answer: ^Answer) {
		is_declaration := usage.role == .Declaration || usage.role == .Package_Clause
		if is_declaration && !answer.includes_declaration {
			return
		}
		append(&answer.locations, request.location_of(answer.ctx, usage.file, usage.start, usage.end))
	})
	return answer.locations[:]
}
