package testkit

import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "core:slice"
import "core:strings"
import "core:testing"

INACTIVE_TARGET :: "linux_amd64"

@(private = "file")
ROOT_PLACEHOLDER :: "@ROOT@"

expect_inactive :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	files := parse_or_report(t, source, loc, []string{"off", "lingering"})
	if len(files) == 0 {
		return
	}
	written := slice.clone(files)
	for &file in written {
		if file.path == workspace.CONFIG_NAME {
			escaped, _ := strings.replace_all(fixture_root(), `\`, `\\`, context.temp_allocator)
			filled, _ := strings.replace_all(file.source.text, ROOT_PLACEHOLDER, escaped)
			file.source.text = filled
		}
	}
	directory := create_directory(written)
	defer remove_directory(directory)
	if _, is_configured := find_file(files, workspace.CONFIG_NAME); !is_configured {
		configure_odin_root(directory, fixture_root(), `"target": "` + INACTIVE_TARGET + `"`)
	}
	resolver := open_resolver(directory)
	defer close_resolver(resolver)
	open_in_editor(resolver, written)
	actual := slice.clone(files)
	for &file in actual {
		if file.path == workspace.CONFIG_NAME {
			continue
		}
		held := snapshot.hold_file(&resolver.files, path_in(resolver.directory, file.path, context.temp_allocator))
		if held == nil {
			report(t, loc, "%s cannot be read", file.path)
			return
		}
		spans, lingering := sema.inactive_code(&resolver.session, held)
		file.source.cursor = nil
		ranges := make([dynamic]Marked_Range)
		for span in spans {
			append(&ranges, Marked_Range{label = "off", start = span.start, end = span.end})
		}
		for span in lingering {
			append(&ranges, Marked_Range{label = "lingering", start = span.start, end = span.end})
		}
		slice.sort_by(ranges[:], proc(a, b: Marked_Range) -> bool {
			return a.start < b.start
		})
		file.source.ranges = ranges[:]
	}
	expected_text, actual_text := render_project(files), render_project(actual)
	if expected_text != actual_text {
		report(t, loc, "other code is inactive.\n--- expected\n%s\n--- actual\n%s", expected_text, actual_text)
	}
}

@(private = "file")
open_in_editor :: proc(resolver: ^Resolver, files: []Project_File) {
	end_resolving(resolver)
	documents := make([dynamic]^syntax.File)
	for file in files {
		if strings.has_suffix(file.path, ".odin") {
			append(&documents, syntax.create(&resolver.documents, path_in(resolver.directory, file.path), 1, file.source.text))
		}
	}
	closed := resolver.view
	resolver.view = snapshot.create({settings = closed.settings, listings = closed.listings, open_files = documents[:], sources = closed.sources}, context.allocator)
	snapshot.release(closed)
	for document in documents {
		syntax.release(document)
	}
	begin_resolving(resolver)
}
