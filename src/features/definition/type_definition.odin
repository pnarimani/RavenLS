package definition

import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../trace"

@(private)
find_type_definition :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Location {
	trace.zone("definition: find type definition")
	sites := sema.type_sites(&ctx.resolver, type_at(ctx, request.offset_at(ctx, params.position)))
	locations := make([]lsp.Location, len(sites))
	for site, i in sites {
		locations[i] = request.location_of(ctx, site.file, site.start, site.end)
	}
	return locations
}

@(private = "file")
type_at :: proc(ctx: ^request.Context, offset: int) -> ^sema.Type {
	session := &ctx.resolver
	if symbol := sema.symbol_at(session, ctx.file, offset); symbol != nil {
		if type := sema.type_of(session, symbol); type != nil {
			return type
		}
	}
	path := syntax.path_at(ctx.file, offset, context.temp_allocator)
	if len(path) == 0 {
		return nil
	}
	node := path[len(path) - 1]
	return sema.type_between(session, ctx.file, node.pos.offset, node.end.offset)
}
