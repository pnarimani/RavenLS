package completion

import "../../lsp"
import "../../request"

FEATURE := request.Feature {
	completion = {complete = complete, trigger_characters = {".", ">"}},
}

@(private)
complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	c := Completer {
		ctx        = ctx,
		session    = &ctx.resolver,
		place      = find_place(ctx.file, request.offset_at(ctx, params.position)),
		candidates = make([dynamic]Candidate, context.temp_allocator),
	}
	switch c.slot {
	case .Statement, .Expression, .Definition, .Type, .Literal, .Argument, .Case, .Procedure_Name:
		offer_names(&c)
	case .Member, .Method:
		offer_members(&c)
	case .None, .Top_Level, .Else, .Operator, .Struct_Field, .Parameter, .Foreign, .Break, .Continue, .Selector, .Directive, .Attribute, .Text:
	}
	return finish(&c)
}
