package integration_tests

import "../../src/lsp"
import "../../src/request"
import "../../src/sema"
import "../../src/workspace"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
Lookup_Params :: struct {
	text_document: lsp.Text_Document_Identifier `json:"textDocument"`,
	imported:      string,
	name:          string,
}

@(private = "file")
find_in_import :: proc(ctx: ^request.Context, params: Lookup_Params) -> []lsp.Location {
	directory, is_known := workspace.resolve_import(ctx.view.settings, ctx.file.path, params.imported)
	if !is_known {
		request.fail(ctx, .Request_Failed, "the collection is unknown")
		return nil
	}
	locations := make([dynamic]lsp.Location)
	for symbol in sema.names_in_package(&ctx.resolver, sema.package_in(&ctx.resolver, directory)) {
		if symbol.name == params.name {
			site, _ := sema.declaration_of(&ctx.resolver, symbol)
			append(&locations, request.location_of(ctx, site.file, site.start, site.end))
		}
	}
	return locations[:]
}

@(private = "file")
LOOKUPS := []request.Method{request.method("test/findInImport", find_in_import, speed = .Slow)}

@(test)
requests_reach_every_collection_through_the_server :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== ravenls.json5\n{\"collections\": {\"engine\": \"engine\"}}\n=== main.odin\npackage game\n=== engine/render/render.odin\npackage render\n\nold :: proc() {}\n")
	options := testkit.default_options()
	options.features = {{methods = LOOKUPS}}
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)

	testkit.type_in_editor(client, `
=== engine/render/render.odin
 package render
 
-old :: proc() {}
+draw :: proc() {}
`)
	cases := []struct {imported, name, file: string}{
		{"core:strings", "to_upper", "strings/conversion.odin"},
		{"base:runtime", "Context", "runtime/core.odin"},
		{"vendor:raylib", "InitWindow", "raylib/raylib.odin"},
		{"engine:render", "draw", "render/render.odin"},
	}
	for c in cases {
		params := Lookup_Params{{testkit.uri_in(client, "main.odin")}, c.imported, c.name}
		locations, ok := testkit.request_result(client, "test/findInImport", params, []lsp.Location)
		if ok && testing.expectf(t, len(locations) == 1, "%s:%s was found %d times", c.imported, c.name, len(locations)) {
			testing.expectf(t, strings.has_suffix(locations[0].uri, c.file), "%s is in %s", c.name, locations[0].uri)
		}
	}
}
