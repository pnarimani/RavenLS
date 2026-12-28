package testkit

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/files"
import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Resolver :: struct {
	directory: string,
	documents: arenas.Pool,
	settings:  arenas.Pool,
	store:     files.Store,
	cache:     sema.Cache,
	token:     cancellation.Token,
	view:      ^snapshot.View,
	held:      snapshot.Request_Files,
	session:   sema.Session,
}

open_resolver :: proc(directory: string) -> ^Resolver {
	context.allocator = runtime.heap_allocator()
	resolver := new(Resolver)
	resolver.directory = workspace.canonical_path(directory)
	arenas.init(&resolver.documents, syntax.ARENA_LIMITS)
	arenas.init(&resolver.settings, workspace.SETTINGS_ARENA_LIMITS)
	files.init_store(&resolver.store, &resolver.documents)
	sema.init_cache(&resolver.cache)
	settings := workspace.load_settings(&resolver.settings, {resolver.directory})
	root := files.create_root(&resolver.store)
	resolver.view = snapshot.create({settings = settings, root = root})
	workspace.release_settings(settings)
	files.release(root)
	begin_resolving(resolver)
	return resolver
}

begin_resolving :: proc(resolver: ^Resolver) {
	context.allocator = runtime.heap_allocator()
	resolver.held = snapshot.begin_files(resolver.view)
	resolver.session = sema.begin(&resolver.held, &resolver.cache, &resolver.token)
}

end_resolving :: proc(resolver: ^Resolver) {
	sema.end(&resolver.session)
	snapshot.end_files(&resolver.held)
}

report_changes :: proc(resolver: ^Resolver, paths: ..string) {
	context.allocator = runtime.heap_allocator()
	walk: files.Walk
	files.init_walk(&walk, {resolver.directory}, allocator = context.temp_allocator)
	rewritten := make([]bool, len(paths), context.temp_allocator)
	slice.fill(rewritten, true)
	files.gather(&walk, resolver.view.root, paths, rewritten)
	next, _ := files.apply(resolver.view.root, walk.facts[:], allocator = context.temp_allocator)
	if next == nil {
		return
	}
	defer files.release(next)
	contents := resolver.view^
	contents.root = next
	contents.open_files = nil
	view := snapshot.create(contents, resolver.view.allocator)
	snapshot.release(resolver.view)
	resolver.view = view
}

close_resolver :: proc(resolver: ^Resolver) {
	context.allocator = runtime.heap_allocator()
	end_resolving(resolver)
	snapshot.release(resolver.view)
	sema.destroy_cache(&resolver.cache)
	files.destroy_store(&resolver.store)
	arenas.destroy(&resolver.settings)
	arenas.destroy(&resolver.documents)
	delete(resolver.directory)
	free(resolver)
}

expect_resolution :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	files, problem := parse_project(source, RESOLUTION_LABELS)
	if problem != "" {
		report(t, loc, "the test's code is malformed: %s", problem)
		return
	}
	directory := create_directory(files)
	defer remove_directory(directory)
	if _, is_configured := find_file(files, workspace.CONFIG_NAME); !is_configured {
		configure_odin_root(directory, ODIN_ROOT)
	}
	resolver := open_resolver(directory)
	defer close_resolver(resolver)

	definitions := definition_places(files)
	checked := 0
	actual := slice.clone(files)
	for &project_file, i in actual {
		if !strings.has_suffix(project_file.path, ".odin") {
			continue
		}
		file := snapshot.hold_file(&resolver.held, path_in(resolver.directory, project_file.path))
		actual[i].source.ranges = slice.clone(project_file.source.ranges)
		for &range in actual[i].source.ranges {
			checked += int(range.label != "def")
			range.label, range.message = describe_range(resolver, file, range, definitions)
		}
	}
	if checked == 0 {
		report(t, loc, "mark what should be resolved, for example with <type: int|...|> or <ref|...|>")
		return
	}
	expected_text, actual_text := render_project(files), render_project(actual)
	if expected_text != actual_text {
		report(t, loc, "names resolved to something else.\n--- expected\n%s\n--- actual\n%s", expected_text, actual_text)
	}
}

@(private = "file")
Place :: struct {
	name, path: string,
	start, end: int,
}

@(private = "file")
definition_places :: proc(files: []Project_File) -> []Place {
	places := make([dynamic]Place)
	for file in files {
		for range in file.source.ranges {
			if range.label == "def" {
				append(&places, Place{range.message, file.path, range.start, range.end})
			}
		}
	}
	return places[:]
}

@(private = "file")
describe_range :: proc(resolver: ^Resolver, file: ^syntax.File, range: Marked_Range, definitions: []Place) -> (label, message: string) {
	session := &resolver.session
	switch range.label {
	case "type":
		return "type", sema.text_of_type(session, sema.type_between(session, file, range.start, range.end))
	case "expects":
		return "expects", sema.text_of_type(session, sema.expected_type_at(session, file, range.start))
	case "value":
		return "value", sema.text_of_value(sema.value_between(session, file, range.start, range.end))
	case "candidates":
		return "candidates", describe_call(session, sema.call_at(session, file, range.end))
	}

	symbol := sema.symbol_at(session, file, range.start)
	if range.label == "kind" {
		return "kind", fmt.aprint(symbol.kind) if symbol != nil else "nothing"
	}
	site, is_declared := sema.declaration_of(session, symbol)
	if range.label == "nothing" {
		return "nothing" if symbol == nil else "found", ""
	}
	if range.label != "ref" && range.label != "def" {
		return range.label, range.message
	}
	if !is_declared {
		return "unresolved", ""
	}
	path := strings.trim_prefix(slashed(site.file.path[min(len(resolver.directory), len(site.file.path)):], context.temp_allocator), "/")
	for place in definitions {
		if place.path == path && place.start == site.start && place.end == site.end {
			return range.label, place.name
		}
	}
	line := strings.count(site.file.text[:site.start], "\n") + 1
	return "resolved", fmt.aprintf("%s in line %d of %s", site.file.text[site.start:site.end], line, os.base(site.file.path))
}

@(private = "file")
describe_call :: proc(session: ^sema.Session, call: sema.Call) -> string {
	names := make([dynamic]string)
	for candidate, i in call.candidates {
		if call.outcome == .Selected && i > 0 {
			break
		}
		if call.outcome == .Ambiguous && candidate.fit != call.candidates[0].fit {
			break
		}
		append(&names, candidate.symbol.name if candidate.symbol != nil else "?")
	}
	return fmt.aprintf("%v %s", call.outcome, strings.join(names[:], ", "))
}
