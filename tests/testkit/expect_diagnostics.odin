package testkit

import "../../src/lsp"
import "../../src/text"
import "core:slice"
import "core:strings"
import "core:time"

DIAGNOSTICS_TIMEOUT :: 10 * time.Second

Published :: struct {
	version: Maybe(int),
	items:   []lsp.Diagnostic,
}

expect_diagnostics :: proc(client: ^Client, source: string, timeout := DIAGNOSTICS_TIMEOUT, loc := #caller_location) {
	context.allocator = client.allocator
	files := parse_or_report(client.t, source, loc)
	deadline := time.time_add(time.now(), timeout)
	for {
		if diagnostics_match(client, files) {
			return
		}
		call, arrived := wait_for_call(client, .Notification, "textDocument/publishDiagnostics", time.diff(time.now(), deadline))
		if !arrived {
			break
		}
		params: lsp.Publish_Diagnostics_Params
		if lsp.decode(call.params, &params) {
			client.diagnostics[document_path(client, params.uri)] = {params.version, params.diagnostics}
		}
	}
	actual := make([]Project_File, len(files))
	for file, i in files {
		actual[i] = {file.path, {text = file.source.text, ranges = diagnostic_ranges(client, file.path, file.source.text)}}
	}
	report(client.t, loc, "wrong diagnostics.\n--- expected\n%s\n--- actual\n%s", render_project(files), render_project(actual))
}

@(private = "file")
diagnostics_match :: proc(client: ^Client, files: []Project_File) -> bool {
	for file in files {
		published, is_published := client.diagnostics[file.path]
		if !is_published {
			return false
		}
		version, has_version := published.version.?
		if document, is_open := client.documents[file.path]; is_open && has_version && version != document.version {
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
		message, _, _ := strings.partition(diagnostic.message, "\n")
		append(
			&ranges,
			Marked_Range {
				label = LABELS[diagnostic.severity.? or_else .Error],
				message = message,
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
