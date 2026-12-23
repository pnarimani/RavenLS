package definition

import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "core:odin/ast"

@(private)
find_declaration :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Location {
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
	if site, is_declared := sema.declaration_of(session, group_called_at(ctx, offset)); is_declared {
		return only(request.location_of(ctx, site.file, site.start, site.end))
	}
	return find_definition(ctx, params)
}

@(private = "file")
group_called_at :: proc(ctx: ^request.Context, offset: int) -> ^sema.Symbol {
	path := syntax.path_at(ctx.file, offset, context.temp_allocator)
	ident := syntax.ident_of_path(path)
	if ident == nil {
		return nil
	}
	callee: ^ast.Node = ident
	#reverse for node in path[:len(path) - 1] {
		#partial switch parent in node.derived {
		case ^ast.Selector_Expr:
			if parent.field != callee {
				return nil
			}
			callee = parent
		case ^ast.Call_Expr:
			if parent.expr != callee {
				return nil
			}
			call := sema.call_at(&ctx.resolver, ctx.file, parent.open.offset + 1)
			return call.group if call.node == parent else nil
		case:
			return nil
		}
	}
	return nil
}

@(private = "file")
only :: proc(location: lsp.Location) -> []lsp.Location {
	locations := make([]lsp.Location, 1)
	locations[0] = location
	return locations
}
