package workspace_symbols

import "../../index"
import "../../lsp"
import "../../request"
import "../../trace"
import "../../workspace"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.workspace_symbol_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("workspace/symbol", search_symbols, speed = .Slow)}

@(private)
MAX_SYMBOLS :: 200

@(private, rodata)
DEPRECATED := []lsp.Symbol_Tag{.Deprecated}

@(private)
search_symbols :: proc(ctx: ^request.Context, params: lsp.Workspace_Symbol_Params) -> []lsp.Workspace_Symbol {
	if ctx.view.index == nil {
		return nil
	}
	found := index.search(ctx.view.index, {text = params.query, limit = MAX_SYMBOLS}, &ctx.cancellation)
	trace.zone("workspace symbols: write answer")
	symbols := make([]lsp.Workspace_Symbol, len(found))
	for declaration, i in found {
		symbols[i] = {
			name           = declaration.name,
			kind           = request.symbol_kind_of(declaration.kind),
			tags           = DEPRECATED if .Deprecated in declaration.flags else nil,
			container_name = container_of(declaration.pkg),
			location       = {workspace.uri_in_editor(ctx.view.sources, declaration.path), index.name_range(declaration, ctx.client.encoding)},
		}
	}
	return symbols
}

@(private)
container_of :: proc(pkg: index.Package) -> string {
	return pkg.name if pkg.is_in_workspace || pkg.import_name == "" else pkg.import_name
}
