package index_methods

import "../../../src/index"
import "../../../src/lsp"
import "../../../src/request"
import "../../../src/snapshot"
import "../../../src/workspace"
import "core:strings"

METHODS := []request.Method {
	request.method("test/isIndexComplete", is_index_complete),
	request.method("test/findSymbols", find_symbols, speed = .Slow),
	request.method("test/findExported", find_exported),
	request.method("test/findMethods", find_methods),
	request.method("test/findPackages", find_packages),
	request.method("test/findMentions", find_mentions),
}

Text_Params :: struct {
	text: string,
}

Found_Symbol :: struct {
	name:      string,
	signature: string,
	import_of: string `json:"importOf"`,
	location:  lsp.Location,
}

@(private)
is_index_complete :: proc(ctx: ^request.Context, params: struct {}) -> bool {
	return ctx.view.index != nil && ctx.view.index.is_complete && ctx.view.pending == 0
}

@(private)
find_symbols :: proc(ctx: ^request.Context, params: Text_Params) -> []Found_Symbol {
	return describe(ctx, index.search(ctx.view.index, {text = params.text, limit = 50}, &ctx.cancellation))
}

@(private)
find_exported :: proc(ctx: ^request.Context, params: Text_Params) -> []Found_Symbol {
	return describe(ctx, index.exported(ctx.view.index, {name = params.text}))
}

@(private)
find_methods :: proc(ctx: ^request.Context, params: Text_Params) -> []Found_Symbol {
	matches := index.procedures_accepting(ctx.view.index, {type = params.text}, &ctx.cancellation)
	declarations := make([]index.Declaration, len(matches))
	for match, i in matches {
		declarations[i] = match.declaration
	}
	return describe(ctx, declarations)
}

@(private)
find_packages :: proc(ctx: ^request.Context, params: Text_Params) -> []string {
	found := index.packages(ctx.view.index, params.text)
	paths := make([]string, len(found))
	for pkg, i in found {
		paths[i] = pkg.import_path if pkg.import_path != "" else pkg.name
	}
	return paths
}

@(private)
find_mentions :: proc(ctx: ^request.Context, params: Text_Params) -> []string {
	found, _ := snapshot.files_mentioning(ctx.view, params.text)
	uris := make([]string, len(found))
	for file, i in found {
		uris[i] = workspace.uri_in_editor(ctx.view.sources, file.path)
	}
	return uris
}

@(private)
describe :: proc(ctx: ^request.Context, declarations: []index.Declaration) -> []Found_Symbol {
	found := make([]Found_Symbol, len(declarations))
	for declaration, i in declarations {
		found[i] = {
			name      = declaration.name,
			signature = declaration.signature,
			import_of = strings.clone(declaration.pkg.import_path),
			location  = {workspace.uri_in_editor(ctx.view.sources, declaration.path), index.name_range(declaration, ctx.client.encoding)},
		}
	}
	return found
}
