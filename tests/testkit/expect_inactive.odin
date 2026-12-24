package testkit

import "../../src/sema"
import "../../src/snapshot"
import "../../src/workspace"
import "core:slice"
import "core:strings"
import "core:testing"

INACTIVE_TARGET :: "linux_amd64"

@(private = "file")
ROOT_PLACEHOLDER :: "@ROOT@"

expect_inactive :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	files := parse_or_report(t, source, loc, []string{"off"})
	if len(files) == 0 {
		return
	}
	written := slice.clone(files)
	for &file in written {
		if file.path == workspace.CONFIG_NAME {
			filled, _ := strings.replace_all(file.source.text, ROOT_PLACEHOLDER, fixture_root())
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
		spans := sema.inactive_code(&resolver.session, held)
		file.source.cursor = nil
		file.source.ranges = make([]Marked_Range, len(spans))
		for span, i in spans {
			file.source.ranges[i] = {label = "off", start = span.start, end = span.end}
		}
	}
	expected_text, actual_text := render_project(files), render_project(actual)
	if expected_text != actual_text {
		report(t, loc, "other code is inactive.\n--- expected\n%s\n--- actual\n%s", expected_text, actual_text)
	}
}
