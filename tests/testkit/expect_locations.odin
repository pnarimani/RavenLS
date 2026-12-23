package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:slice"
import "core:strings"

expect_definition :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "def", "textDocument/definition", loc)
}

expect_type_definition :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "def", "textDocument/typeDefinition", loc)
}

expect_references :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "ref", "textDocument/references", loc)
}

expect_definition_in_library :: proc(target: Target, source: string, file: string, name: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	locations, answered := request_locations(&session, "textDocument/definition", loc)
	if !answered {
		return
	}
	found := make([dynamic]string)
	for location in locations {
		path := document_path(session.client, location.uri)
		code := read_file("/", path)
		lines := text.line_starts(code)
		start := text.offset_at(code, lines, location.range.start, session.client.encoding)
		end := text.offset_at(code, lines, location.range.end, session.client.encoding)
		if len(locations) == 1 && strings.has_suffix(path, file) && code[start:end] == name {
			return
		}
		append(&found, strings.concatenate({path, ": ", code[start:end]}))
	}
	report(t, loc, "expected the definition of %s in %s, but found:\n%s", name, file, strings.join(found[:], "\n"))
}

@(private = "file")
expect_locations :: proc(target: Target, source, label, method: string, loc: runtime.Source_Code_Location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	locations, answered := request_locations(&session, method, loc)
	if !answered {
		return
	}
	actual := place_locations(&session, locations, label)
	expected := make([]Project_File, len(session.files))
	for file, i in session.files {
		wanted := make([dynamic]Marked_Range)
		for range in file.source.ranges {
			if range.label == label {
				append(&wanted, range)
			}
		}
		expected[i] = file
		expected[i].source.ranges = wanted[:]
	}
	expected_text, actual_text := render_project(expected), render_project(actual)
	if expected_text != actual_text {
		report(t, loc, "%s found something else.\n--- expected\n%s\n--- actual\n%s", method, expected_text, actual_text)
	}
}

@(private = "file")
request_locations :: proc(session: ^Session, method: string, loc: runtime.Source_Code_Location) -> ([]lsp.Location, bool) {
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(session.client.t, loc, "the test's code has no cursor <|>")
		return nil, false
	}
	params := lsp.Reference_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
	}
	params.ctx.include_declaration = true
	return request_result(session.client, method, params, []lsp.Location, loc)
}

@(private = "file")
place_locations :: proc(session: ^Session, locations: []lsp.Location, label: string) -> []Project_File {
	placed := make([dynamic]Project_File)
	for file in session.files {
		append(&placed, Project_File{file.path, {text = file.source.text, cursor = file.source.cursor}})
	}
	for location in locations {
		path := document_path(session.client, location.uri)
		if _, known := find_file(placed[:], path); !known {
			append(&placed, Project_File{path, {text = code_at(session.client, path)}})
		}
		file, _ := find_file(placed[:], path)
		lines := text.line_starts(file.source.text)
		ranges := slice.to_dynamic(file.source.ranges)
		append(
			&ranges,
			Marked_Range {
				label = label,
				start = text.offset_at(file.source.text, lines, location.range.start, session.client.encoding),
				end = text.offset_at(file.source.text, lines, location.range.end, session.client.encoding),
			},
		)
		file.source.ranges = ranges[:]
	}
	return placed[:]
}

@(private)
position_in :: proc(client: ^Client, code: string, offset: int) -> lsp.Position {
	return text.position_at(code, text.line_starts(code), offset, client.encoding)
}
