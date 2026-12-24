package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:slice"
import "core:strings"
import "core:time"

DIAGNOSTICS_TIMEOUT :: ANSWER_TIMEOUT
QUIET_TIME :: 300 * time.Millisecond

Published :: struct {
	version: Maybe(int),
	items:   []lsp.Diagnostic,
}

expect_diagnostics :: proc(client: ^Client, source: string, timeout := DIAGNOSTICS_TIMEOUT, loc := #caller_location) {
	context.allocator = client.allocator
	files := parse_or_report(client.t, source, loc)
	for file in files {
		if len(file.source.ranges) > 0 {
			check_diagnostics(client, files, timeout, loc)
			return
		}
	}
	report(client.t, loc, "mark the expected diagnostics, or use expect_no_diagnostics")
}

expect_no_diagnostics :: proc(client: ^Client, source: string, timeout := DIAGNOSTICS_TIMEOUT, loc := #caller_location) {
	context.allocator = client.allocator
	files := parse_or_report(client.t, source, loc)
	for file in files {
		if len(file.source.ranges) > 0 {
			report(client.t, loc, "no diagnostics are expected, but some are marked")
			return
		}
	}
	check_diagnostics(client, files, timeout, loc, quiet = QUIET_TIME)
}

expect_diagnostics_throughout :: proc(client: ^Client, source: string, loc := #caller_location) {
	context.allocator = client.allocator
	files := parse_or_report(client.t, source, loc)
	for are_diagnostics_outdated(client, files) && receive_diagnostics(client, DIAGNOSTICS_TIMEOUT) {}
	for diagnostics_match(client, files) && receive_diagnostics(client, 4 * QUIET_TIME) {}
	check_diagnostics(client, files, 0, loc)
}

@(private = "file")
check_diagnostics :: proc(client: ^Client, files: []Project_File, timeout: time.Duration, loc: runtime.Source_Code_Location, quiet := time.Duration(0)) {
	started := time.tick_now()
	for {
		is_matching := diagnostics_match(client, files)
		if is_matching && quiet == 0 {
			return
		}
		remaining := timeout - time.tick_since(started)
		if !receive_diagnostics(client, quiet if is_matching else remaining) {
			if is_matching {
				return
			}
			break
		}
	}
	actual := make([]Project_File, len(files))
	for file, i in files {
		ranges := diagnostic_ranges(client, file.path, file.source.text)
		for &range in ranges {
			range.message, _, _ = strings.partition(range.message, "\n")
		}
		actual[i] = {file.path, {text = file.source.text, ranges = ranges}}
	}
	report(client.t, loc, "wrong diagnostics.\n--- expected\n%s\n--- actual\n%s", render_project(files), render_project(actual))
}

receive_diagnostics :: proc(client: ^Client, timeout: time.Duration) -> bool {
	context.allocator = client.allocator
	call := wait_for_call(client, .Notification, "textDocument/publishDiagnostics", timeout) or_return
	params: lsp.Publish_Diagnostics_Params
	if lsp.decode(call.params, &params) {
		client.diagnostics[document_path(client, params.uri)] = {params.version, params.diagnostics}
	}
	return true
}

@(private = "file")
are_diagnostics_outdated :: proc(client: ^Client, files: []Project_File) -> bool {
	for file in files {
		document, is_open := client.documents[file.path]
		version, has_version := client.diagnostics[file.path].version.?
		if is_open && has_version && version != document.version {
			return true
		}
	}
	return false
}

@(private = "file")
diagnostics_match :: proc(client: ^Client, files: []Project_File) -> bool {
	for file in files {
		published, is_published := client.diagnostics[file.path]
		document, is_open := client.documents[file.path]
		if !is_published {
			if is_open || len(file.source.ranges) > 0 {
				return false
			}
			continue
		}
		if version, has_version := published.version.?; is_open && (!has_version || version != document.version) {
			return false
		}
		actual := diagnostic_ranges(client, file.path, file.source.text)
		if len(actual) != len(file.source.ranges) {
			return false
		}
		expected := slice.clone(file.source.ranges)
		slice.sort_by(expected, comes_before)
		for range, i in expected {
			found := actual[i]
			if range.label != found.label || range.start != found.start || range.end != found.end || !strings.contains(found.message, range.message) {
				return false
			}
		}
	}
	return true
}

@(private = "file")
diagnostic_ranges :: proc(client: ^Client, path, code: string) -> []Marked_Range {
	LABELS := [lsp.Diagnostic_Severity]string {
		.Error       = "error",
		.Warning     = "warning",
		.Information = "info",
		.Hint        = "hint",
	}
	lines := text.line_starts(code)
	ranges := make([dynamic]Marked_Range)
	for diagnostic in client.diagnostics[path].items {
		append(
			&ranges,
			Marked_Range {
				label = LABELS[diagnostic.severity.? or_else .Error],
				message = diagnostic.message,
				start = text.offset_at(code, lines, diagnostic.range.start, client.encoding),
				end = text.offset_at(code, lines, diagnostic.range.end, client.encoding),
			},
		)
	}
	slice.sort_by(ranges[:], comes_before)
	return ranges[:]
}

@(private = "file")
comes_before :: proc(a, b: Marked_Range) -> bool {
	if a.start != b.start {
		return a.start < b.start
	}
	if a.end != b.end {
		return a.end < b.end
	}
	return a.label < b.label
}
