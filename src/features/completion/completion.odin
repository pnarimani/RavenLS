package completion

import "../../lsp"
import "../../request"

FEATURE := request.Feature {
	completion = {complete = complete, resolve = resolve, trigger_characters = {".", ">"}},
}

@(private)
complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	c := Completer {
		ctx        = ctx,
		session    = &ctx.resolver,
		place      = find_place(ctx.file, request.offset_at(ctx, params.position)),
		candidates = make([dynamic]Candidate, context.temp_allocator),
	}
	#partial switch c.slot {
	case .Literal:
		if !offer_fields(&c) {
			offer_names(&c)
		}
	case .Case:
		if !offer_missing_variants(&c) {
			offer_names(&c)
		}
	case .Argument:
		offer_names(&c)
		offer_parameters(&c)
	case .Statement, .Expression, .Definition, .Type, .Procedure_Name:
		offer_names(&c)
	case .Foreign:
		offer_libraries(&c)
	case .Break, .Continue:
		offer_labels(&c)
	case .Selector:
		offer_selectors(&c)
	case .Member, .Method:
		offer_members(&c)
	}
	offer_keywords(&c)
	return finish(&c)
}
