package integration_tests

import "../../src/arenas"
import "../../src/index"
import "../../src/request"
import "../../src/service"
import "../../src/services/indexing"
import "../../src/syntax"
import "../../src/tasks"
import "../../src/workspace"
import "../probes/index_methods"
import "../testkit"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
LARGE_FILE :: 100_000

@(private = "file")
Comparison :: struct {
	pool:         ^arenas.Pool,
	settings:     ^workspace.Settings,
	place:        index.Place,
	path:         string,
	declarations: int,
	memory:       int,
	size:         int,
	same:         bool,
}

@(private = "file")
compare_outline_with_tree :: proc(data: rawptr) {
	comparison := (^Comparison)(data)
	outlined := workspace.read_from_disk(comparison.pool, comparison.path, "")
	defer syntax.release(outlined)
	whole := workspace.read_from_disk(comparison.pool, comparison.path, "")
	defer syntax.release(whole)
	_ = syntax.outline(outlined)
	comparison.memory = syntax.memory_of(outlined)
	comparison.size = len(outlined.text)
	ours := index.draft_file(outlined, comparison.place, comparison.settings, context.temp_allocator)
	expected := index.draft_file(whole, comparison.place, comparison.settings, context.temp_allocator)
	comparison.declarations = len(ours.declarations)
	comparison.same = reflect.equal(ours, expected, true)
	for declaration in ours.declarations {
		comparison.same &&= strings.has_prefix(outlined.text[declaration.name_start:], declaration.name)
	}
}

@(test)
outlines_index_every_library_file_like_whole_trees :: proc(t: ^testing.T) {
	listing: virtual.Arena
	defer virtual.arena_destroy(&listing)
	context.allocator = virtual.arena_allocator(&listing)
	pool, settings_pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	arenas.init(&settings_pool, workspace.SETTINGS_ARENA_LIMITS)
	defer arenas.destroy(&settings_pool)
	settings := workspace.load_settings(&settings_pool, nil)
	defer workspace.release_settings(settings)

	comparisons := make([dynamic]Comparison)
	for collection in ([]string{"base", "core", "vendor"}) {
		for pkg in workspace.survey_packages(strings.concatenate({ODIN_ROOT, "/", collection})) {
			for file in pkg.files {
				append(&comparisons, Comparison{pool = &pool, settings = settings, place = {directory = pkg.directory}, path = file.path})
			}
		}
	}
	workers: tasks.Pool
	tasks.start(&workers, 8)
	for &comparison in comparisons {
		tasks.submit(&workers, .Interactive, compare_outline_with_tree, &comparison)
	}
	tasks.stop(&workers)

	declarations := 0
	for comparison in comparisons {
		testing.expectf(t, comparison.same, "%s is indexed differently", comparison.path)
		if comparison.size > LARGE_FILE {
			testing.expectf(t, comparison.memory <= comparison.size * workspace.OUTLINE_BYTES_PER_CODE_BYTE, "%s needs %d bytes", comparison.path, comparison.memory)
		}
		declarations += comparison.declarations
	}
	testing.expectf(t, declarations > 100_000, "only %d declarations were compared", declarations)
}

@(private = "file")
SERVICES := []service.Service{indexing.SERVICE}

@(private = "file")
FEATURES := []request.Feature{{methods = index_methods.METHODS}}

@(private = "file")
start_with_index :: proc(t: ^testing.T, source: string) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(source)
	options := testkit.default_options()
	options.features = FEATURES
	options.services = SERVICES
	options.worker_count = 8
	client := testkit.start_in_process_server(t, files, options)
	testkit.wait_for_index(client)
	return client
}

@(private = "file")
find :: proc(client: ^testkit.Client, method, text: string, loc := #caller_location) -> []index_methods.Found_Symbol {
	found, _ := testkit.request_result(client, method, index_methods.Text_Params{text}, []index_methods.Found_Symbol, loc)
	return found
}

@(private = "file")
PROJECT :: `
=== odinls.json
{"collections": {"engine": "libs/engine"}}
=== main.odin
package game

import "core:strings"
import "engine:render"

Name :: struct { using builder: strings.Builder }

main :: proc() { render.draw() }
=== libs/engine/render/render.odin
package render

draw :: proc() {}
`

@(test)
auto_import_finds_names_in_every_collection :: proc(t: ^testing.T) {
	client := start_with_index(t, PROJECT)
	defer testkit.disconnect(client)
	cases := []struct {name, expected: string}{
		{"to_upper", "core:strings"},
		{"InitWindow", "vendor:raylib"},
		{"Raw_Slice", "base:runtime"},
		{"volatile_load", "base:intrinsics"},
		{"unmarshal", "core:encoding/json"},
		{"draw", "engine:render"},
	}
	for c in cases {
		imports := make([dynamic]string, context.temp_allocator)
		for found in find(client, "test/findExported", c.name) {
			append(&imports, found.import_of)
		}
		testing.expectf(t, slice.contains(imports[:], c.expected), "%s is offered from %q", c.name, imports)
	}
}

@(test)
fake_methods_reach_real_libraries_through_using :: proc(t: ^testing.T) {
	client := start_with_index(t, PROJECT)
	defer testkit.disconnect(client)
	directory := workspace.canonical_path(client.directory, context.temp_allocator)
	names := make([dynamic]string, context.temp_allocator)
	for found in find(client, "test/findMethods", fmt.tprintf(`"%s".Name`, directory)) {
		append(&names, fmt.tprintf("%s.%s", found.import_of, found.name))
	}
	for expected in ([]string{"core:strings.to_string", "core:strings.write_string", "core:strings.builder_reset"}) {
		testing.expectf(t, slice.contains(names[:], expected), "%s is missing", expected)
	}
	testing.expect(t, !slice.contains(names[:], "core:strings.to_upper"))
}

@(test)
locations_from_the_index_point_at_the_name :: proc(t: ^testing.T) {
	client := start_with_index(t, PROJECT)
	defer testkit.disconnect(client)
	for name in ([]string{"read_entire_file", "draw", "unmarshal", "Vector2"}) {
		found := find(client, "test/findSymbols", name)
		testing.expectf(t, len(found) > 0, "%s was not found", name)
		for symbol in found {
			path, _ := workspace.path_from_uri(symbol.location.uri, context.temp_allocator)
			code, error := os.read_entire_file(path, context.temp_allocator)
			testing.expectf(t, error == nil, "%s cannot be read", path)
			line := strings.split_lines(string(code), context.temp_allocator)[symbol.location.range.start.line]
			written := line[symbol.location.range.start.character:symbol.location.range.end.character]
			testing.expect_value(t, written, symbol.name)
		}
	}
}

@(test)
only_the_own_code_is_searched_for_usages :: proc(t: ^testing.T) {
	client := start_with_index(t, PROJECT)
	defer testkit.disconnect(client)
	mentions, _ := testkit.request_result(client, "test/findMentions", index_methods.Text_Params{"draw"}, []string)
	paths := make([dynamic]string, context.temp_allocator)
	for uri in mentions {
		append(&paths, testkit.document_path(client, uri))
	}
	slice.sort(paths[:])
	testing.expectf(t, slice.equal(paths[:], []string{"libs/engine/render/render.odin", "main.odin"}), "got %q", paths)
}
