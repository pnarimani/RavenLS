package definition

import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../trace"
import "core:odin/ast"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.definition_provider = true
		capabilities.declaration_provider = true
		capabilities.type_definition_provider = true
	},
}

@(private)
METHODS := []request.Method {
	request.method("textDocument/definition", find_definition, follows = .Cursor),
	request.method("textDocument/declaration", find_declaration, follows = .Cursor),
	request.method("textDocument/typeDefinition", find_type_definition, follows = .Cursor),
}

@(private)
find_definition :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Location {
	trace.zone("definition: find definition")
	session := &ctx.resolver
	offset := request.offset_at(ctx, params.position)
	locations := make([dynamic]lsp.Location)
	for symbol in sema.meanings_at(session, ctx.file, offset) {
		site, is_declared := sema.declaration_of(session, symbol)
		if symbol.kind == .Import && is_on_import(ctx.file, offset) {
			site, is_declared = sema.package_site(session, symbol.imported)
		}
		if is_declared {
			append(&locations, request.location_of(ctx, site.file, site.start, site.end))
		}
	}
	return locations[:]
}

@(private)
is_on_import :: proc(file: ^syntax.File, offset: int) -> bool {
	path := syntax.path_at(file, offset, context.temp_allocator)
	if len(path) == 0 {
		return false
	}
	_, is_import := path[len(path) - 1].derived.(^ast.Import_Decl)
	return is_import
}
