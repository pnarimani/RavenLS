package definition

import "../../lsp"
import "../../request"
import "../../sema"
import "../../trace"

@(private)
find_declaration :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Location {
	trace.zone("definition: find declaration")
	session := &ctx.resolver
	offset := request.offset_at(ctx, params.position)
	if exposure, is_exposed := sema.exposure_at(session, ctx.file, offset); is_exposed {
		if site, is_declared := sema.declaration_of(session, exposure.variable); is_declared {
			return only(request.location_of(ctx, site.file, site.start, site.end))
		}
		if exposure.expression != nil {
			return only(request.location_of(ctx, ctx.file, exposure.expression.pos.offset, exposure.expression.end.offset))
		}
	}
	if site, is_declared := sema.declaration_of(session, sema.group_at(session, ctx.file, offset)); is_declared {
		return only(request.location_of(ctx, site.file, site.start, site.end))
	}
	return find_definition(ctx, params)
}

@(private = "file")
only :: proc(location: lsp.Location) -> []lsp.Location {
	locations := make([]lsp.Location, 1)
	locations[0] = location
	return locations
}
