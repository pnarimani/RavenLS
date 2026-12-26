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
=== ravenls.json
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
	testing.expect_value(t, len(find(client, "test/findExported", "GenVertexArrays")), 1)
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

@(private = "file")
CONDITIONS :: []string {
	"ODIN_DEBUG",
	"ODIN_TEST",
	"ODIN_NO_CRT",
	"ODIN_NO_RTTI",
	"ODIN_DISABLE_ASSERT",
	"ODIN_NO_BOUNDS_CHECK",
	"ODIN_NO_TYPE_ASSERT",
	"ODIN_USE_SEPARATE_MODULES",
	"ODIN_VALGRIND_SUPPORT",
	"ODIN_FOREIGN_ERROR_PROCEDURES",
	"ODIN_DEFAULT_TO_NIL_ALLOCATOR",
	"ODIN_DEFAULT_TO_PANIC_ALLOCATOR",
	"ODIN_PLATFORM_SUBTARGET_IOS",
	"ODIN_PLATFORM_SUBTARGET == .Default",
	"ODIN_OPTIMIZATION_MODE == .Minimal",
	"ODIN_BUILD_MODE == .Executable",
	"ODIN_ENDIAN == .Little",
	`ODIN_ENDIAN_STRING == "little"`,
	`ODIN_VENDOR == "odin"`,
	"size_of(rawptr) == 8",
	"size_of(uintptr) == 8",
	"size_of(int) == 8",
	"size_of(uint) == 4",
	"size_of(u16) == 2",
	"size_of(f64) == 8",
	"size_of(i128) == 16",
}

@(private = "file")
TAGS_TO_TRY :: []string {
	"darwin:generic",
	"darwin:default",
	"darwin:Default",
	"!darwin:default",
	"!darwin:generic",
	"darwin:ios",
	"!darwin:ios",
	"darwin:iphone",
	"!darwin:iphone",
	"darwin:iphonesimulator",
	"!darwin:iphonesimulator",
	"darwin:",
	"darwin,",
	"linux,",
	"Darwin",
	"!Darwin",
	"darwin !amd64",
	"!linux !amd64",
	"darwin, !darwin",
	"darwin ignore",
	"ignore, darwin",
	"!ignore",
	"linux, darwin:iphone",
	"darwin:iphone, darwin",
	"darwin:iphone, linux",
	"!darwin:iphone, linux",
	"arm64 darwin:iphone",
	"!darwin:iphone amd64",
	"darwin:default arm64",
	"darwin:default\n#+build arm64",
	"darwin:iphone\n#+build darwin",
	"linux:android",
	"!linux:android",
	"linux:generic",
	"linux:default",
	"windows:generic",
	"darwin // not for windows",
	"linux // darwin",
}

@(private = "file")
build_tags_of_the_library :: proc(t: ^testing.T) -> []string {
	found := make([dynamic]string)
	seen := make(map[string]bool)
	for collection in ([]string{"base", "core", "vendor"}) {
		walker := os.walker_create(strings.concatenate({ODIN_ROOT, "/", collection}))
		defer os.walker_destroy(&walker)
		for info in os.walker_walk(&walker) {
			if info.type != .Regular || !strings.has_suffix(info.name, ".odin") {
				continue
			}
			code, _ := os.read_entire_file(info.fullpath, context.allocator)
			lines := make([dynamic]string)
			rest := string(code)
			for line in strings.split_lines_iterator(&rest) {
				if strings.has_prefix(line, "package ") {
					break
				}
				if strings.has_prefix(line, "#+build ") || line == "#+ignore" {
					append(&lines, line)
				}
			}
			tags := strings.join(lines[:], "\n")
			if tags != "" && !seen[tags] {
				seen[strings.clone(tags)] = true
				append(&found, strings.clone(tags))
			}
		}
	}
	testing.expectf(t, len(found) > 60, "only %d kinds of build tags were found", len(found))
	return found[:]
}

when .Thread not_in ODIN_SANITIZER_FLAGS {
	@(test)
	files_are_built_like_in_the_compiler :: proc(t: ^testing.T) {
		context.allocator = context.temp_allocator
		tags := make([dynamic]string)
		append(&tags, ..build_tags_of_the_library(t))
		for tag in TAGS_TO_TRY {
			append(&tags, strings.concatenate({"#+build ", tag}))
		}
		append(&tags, "#+ignore", "//+build windows", "//+build linux")
		directory := testkit.create_directory(nil)
		defer testkit.remove_directory(directory)
		codes := make([]string, len(tags))
		for tag, i in tags {
			codes[i] = fmt.tprintf("%s\npackage tags\n\nd_%d :: 1\n#panic(\"tag %d;\")\n", tag, i, i)
			testkit.write_file(directory, fmt.tprintf("f%d.odin", i), codes[i])
		}
		pool: arenas.Pool
		arenas.init(&pool, syntax.ARENA_LIMITS)
		defer arenas.destroy(&pool)
		targets := []struct {name, target, subtarget: string} {
			{"darwin_arm64", "darwin_arm64", ""},
			{"linux_amd64", "linux_amd64", ""},
			{"windows_amd64", "windows_amd64", ""},
			{"js_wasm32", "js_wasm32", ""},
			{"darwin_arm64:iphone", "darwin_arm64", "iphone"},
			{"darwin_arm64:iphonesimulator", "darwin_arm64", "iphonesimulator"},
		}
		for target in targets {
			command := make([dynamic]string)
			append(&command, "odin", "check", directory, "-no-entry-point", "-max-error-count:100000", fmt.tprintf("-target:%s", target.target))
			if target.subtarget != "" {
				append(&command, fmt.tprintf("-subtarget:%s", target.subtarget))
			}
			errors, _ := testkit.run(command[:])
			testing.expectf(t, strings.contains(errors, "tag "), "%s: the compiler said nothing: %s", target.name, errors)
			settings: workspace.Settings
			settings.target, _ = workspace.parse_target(target.name)
			for tag, i in tags {
				file := syntax.create(&pool, fmt.tprintf("/work/f%d.odin", i), 1, codes[i])
				defer syntax.release(file)
				is_built := len(index.draft_file(file, {directory = "/work"}, &settings).declarations) > 0
				testing.expectf(t, strings.contains(string(errors), fmt.tprintf("tag %d;", i)) == is_built, "%s: is %q built?", target.name, tag)
			}
		}
	}

	@(test)
	conditions_are_decided_like_in_the_compiler :: proc(t: ^testing.T) {
		context.allocator = context.temp_allocator
		code := strings.builder_make()
		strings.write_string(&code, "package conditions\n\n")
		for condition, i in CONDITIONS {
			fmt.sbprintf(&code, "when %s {{\n\tyes_%d :: 1\n\t#panic(\"yes_%d;\")\n}} else {{\n\tno_%d :: 1\n\t#panic(\"no_%d;\")\n}}\n", condition, i, i, i, i)
		}
		directory := testkit.create_directory({{path = "main.odin", source = {text = strings.to_string(code)}}})
		defer testkit.remove_directory(directory)
		pool: arenas.Pool
		arenas.init(&pool, syntax.ARENA_LIMITS)
		defer arenas.destroy(&pool)
		for target in ([]string{"linux_amd64", "windows_i386", "js_wasm32", "js_wasm64p32", "freestanding_arm64"}) {
			errors, _ := testkit.run({"odin", "check", directory, "-no-entry-point", "-max-error-count:200", fmt.tprintf("-target:%s", target)})
			settings: workspace.Settings
			settings.target, _ = workspace.parse_target(target)
			file := syntax.create(&pool, "/work/main.odin", 1, strings.to_string(code))
			defer syntax.release(file)
			names := make(map[string]bool)
			for declaration in index.draft_file(file, {directory = "/work"}, &settings).declarations {
				if .Untaken in declaration.flags {
					continue
				}
				names[declaration.name] = true
			}
			for condition, i in CONDITIONS {
				for branch in ([]string{"yes", "no"}) {
					name := fmt.tprintf("%s_%d", branch, i)
					testing.expectf(t, strings.contains(string(errors), fmt.tprintf("%s;", name)) == (name in names), "%s: is %q %s?", target, condition, branch)
				}
			}
		}
	}
}

@(test)
fake_methods_follow_the_names_that_libraries_use :: proc(t: ^testing.T) {
	client := start_with_index(t, PROJECT)
	defer testkit.disconnect(client)
	cases := []struct {type: string, method: string, is_offered: bool}{
		{"i32", "core:c/libc.abs", true},
		{"int", "core:c/libc.abs", false},
		{`"ROOT/core/c".int`, "core:c/libc.abs", true},
		{`"ROOT/core/container/queue".Queue(int)`, "core:container/queue.enqueue", true},
		{`^"ROOT/core/strings".Builder`, "core:mem.free", true},
		{`"ROOT/core/strings".Builder`, "core:mem.free", false},
	}
	for c in cases {
		rooted, _ := strings.replace_all(c.type, "ROOT", workspace.canonical_path(ODIN_ROOT, context.temp_allocator), context.temp_allocator)
		separator := [1]u8{os.Path_Separator}
		type, _ := strings.replace_all(rooted, "/", string(separator[:]), context.temp_allocator)
		is_offered := false
		for found in find(client, "test/findMethods", type) {
			is_offered ||= fmt.tprintf("%s.%s", found.import_of, found.name) == c.method
		}
		testing.expectf(t, is_offered == c.is_offered, "%s for %s: %v", c.method, type, is_offered)
	}
}
