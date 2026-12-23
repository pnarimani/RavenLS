package integration_tests

import "../../src/lsp"
import "../../src/request"
import "../../src/sema"
import "../../src/syntax"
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
Lookup :: struct {
	name:      string,
	locations: [dynamic]lsp.Location,
}

@(private = "file")
find_in_import :: proc(ctx: ^request.Context, params: Lookup_Params) -> []lsp.Location {
	directory, is_known := workspace.resolve_import(ctx.view.settings, ctx.file.path, params.imported)
	if !is_known {
		request.fail(ctx, .Request_Failed, "the collection is unknown")
		return nil
	}
	lookup := Lookup{params.name, make([dynamic]lsp.Location)}
	request.visit_files(ctx, request.package_files(ctx, directory), &lookup, proc(ctx: ^request.Context, file: ^syntax.File, lookup: ^Lookup) {
		if start, is_declared := sema.file_scope(&ctx.resolver, file).declarations[lookup.name]; is_declared {
			append(&lookup.locations, request.location_of(ctx, file, start, start + len(lookup.name)))
		}
	})
	return lookup.locations[:]
}

@(private = "file")
LOOKUPS := []request.Method{request.method("test/findInImport", find_in_import, speed = .Slow)}

@(test)
requests_reach_every_collection_through_the_server :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== odinls.json\n{\"collections\": {\"engine\": \"engine\"}}\n=== main.odin\npackage game\n=== engine/render/render.odin\npackage render\n\nold :: proc() {}\n")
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
