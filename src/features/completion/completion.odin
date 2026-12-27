package completion

import "../../index"
import "../../lsp"
import "../../request"
import "../../trace"

FEATURE := request.Feature {
	completion = {complete = complete, resolve = resolve, trigger_characters = {".", ">", "#", "@", "\""}},
}

begin :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> Completer {
	ctx.resolver.trusts_reports = ctx.client.capabilities.workspace.did_change_watched_files.dynamic_registration
	place := find_place(ctx.file, request.offset_at(ctx, params.position))
	c := Completer {
		ctx        = ctx,
		session    = &ctx.resolver,
		place      = place,
		pattern    = index.prepare_pattern(place.prefix),
		candidates = make([dynamic]Candidate, context.temp_allocator),
	}
	c.restriction = restriction_of(&c)
	return c
}

@(private)
complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	trace.zone("completion: complete")
	c := begin(ctx, params)
	if params.ctx.trigger_kind == .Trigger_Character && !belongs_to(params.ctx.trigger_character, c.slot) {
		return {}
	}
	#partial switch c.slot {
	case .Literal:
		if !offer_fields(&c) {
			offer_names(&c)
		}
	case .Case:
		switch {
		case !is_in_type_switch(&c):
			offer_names(&c)
		case offer_missing_variants(&c):
			c.slot = .None
		case:
			c.slot = .Type
			offer_names(&c)
		}
	case .Argument:
		if !offer_fields_to_measure(&c) {
			offer_names(&c)
			offer_parameters(&c)
		}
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
	case .Attribute:
		offer_attributes(&c)
	case .Directive:
		offer_directives(&c)
	case .Unroll_Count:
		offer_unroll_counts(&c)
	case .Unroll_Argument:
		offer_unroll_tail(&c)
	case .Unroll_Value:
		offer_unroll_values(&c)
	case .Text:
		offer_texts(&c, params.ctx.trigger_kind == .Trigger_Character)
	}
	#partial switch c.slot {
	case .Statement, .Expression, .Definition, .Type, .Literal, .Argument, .Case, .Procedure_Name:
		offer_other_packages(&c)
	}
	offer_keywords(&c)
	return finish(&c)
}

@(private = "file")
belongs_to :: proc(character: string, slot: Slot) -> bool {
	switch character {
	case ".":
		return slot == .Member || slot == .Selector
	case ">":
		return slot == .Method
	case "#":
		return slot == .Directive
	case "@":
		return slot == .Attribute
	}
	return slot == .Text
}
