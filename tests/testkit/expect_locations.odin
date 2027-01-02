package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

expect_definition :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "def", "textDocument/definition", "use expect_no_definition", loc)
}

expect_no_definition :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "def", "textDocument/definition", "", loc)
}

expect_type_definition :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "def", "textDocument/typeDefinition", "use expect_no_type_definition", loc)
}

expect_no_type_definition :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "def", "textDocument/typeDefinition", "", loc)
}

expect_declaration :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "def", "textDocument/declaration", "use expect_no_definition", loc)
}

expect_references :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "ref", "textDocument/references", "use expect_no_references", loc)
}

expect_references_without_declaration :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "ref", "textDocument/references", "use expect_no_references", loc, includes_declaration = false)
}

expect_library_references :: proc(target: Target, source, library_file, name: string, loc := #caller_location) {
	expect_locations(target, source, "ref", "textDocument/references", "use expect_no_references", loc, library = {library_file, name})
}

expect_no_references :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "ref", "textDocument/references", "", loc)
}

expect_implementations :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "impl", "textDocument/implementation", "use expect_no_implementations", loc)
}

expect_no_implementations :: proc(target: Target, source: string, loc := #caller_location) {
	expect_locations(target, source, "impl", "textDocument/implementation", "", loc)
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
		code := read_absolute(path)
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
Library_Name :: struct {
	file, name: string,
}

@(private = "file")
expect_locations :: proc(target: Target, source, label, method, alternative: string, loc: runtime.Source_Code_Location, includes_declaration := true, library := Library_Name{}) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	files := parse_or_report(t, source, loc)
	if !are_labels_meaningful(t, files, label, alternative, loc) {
		return
	}
	session: Session
	ok: bool
	if label != "def" {
		session, ok = begin_indexed_session(target, files, loc)
	} else {
		session, ok = begin_session(target, files, loc)
	}
	defer end_session(session)
	if !ok {
		return
	}
	locations, answered := request_locations(&session, method, loc, includes_declaration)
	if !answered {
		return
	}
	if library.name != "" {
		locations = without_library(&session, locations, library, loc)
	}
	actual := place_locations(&session, locations, label)
	expected_text, actual_text := render_project(session.files), render_project(actual)
	if expected_text != actual_text {
		report(t, loc, "%s found something else.\n--- expected\n%s\n--- actual\n%s", method, expected_text, actual_text)
	}
}

@(private = "file")
are_labels_meaningful :: proc(t: ^testing.T, files: []Project_File, label, alternative: string, loc: runtime.Source_Code_Location) -> bool {
	count := 0
	for file in files {
		for range in file.source.ranges {
			if range.label != label {
				report(t, loc, "<%s| has no meaning here, only <%s| does", range.label, label)
				return false
			}
			count += 1
		}
	}
	if len(files) > 0 && count == 0 && alternative != "" {
		report(t, loc, "mark what should be found with <%s|...|>, or %s", label, alternative)
		return false
	}
	return len(files) > 0
}

@(private = "file")
request_locations :: proc(session: ^Session, method: string, loc: runtime.Source_Code_Location, includes_declaration := true) -> ([]lsp.Location, bool) {
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(session.client.t, loc, "the test's code has no cursor <|>")
		return nil, false
	}
	params := lsp.Reference_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
	}
	params.ctx.include_declaration = includes_declaration
	return request_result(session.client, method, params, []lsp.Location, loc)
}

@(private = "file")
without_library :: proc(session: ^Session, locations: []lsp.Location, library: Library_Name, loc: runtime.Source_Code_Location) -> []lsp.Location {
	inside := make([dynamic]lsp.Location)
	outside := make([dynamic]string)
	for location in locations {
		path := document_path(session.client, location.uri)
		if !os.is_absolute_path(path) {
			append(&inside, location)
			continue
		}
		code := read_absolute(path)
		lines := text.line_starts(code)
		start := text.offset_at(code, lines, location.range.start, session.client.encoding)
		end := text.offset_at(code, lines, location.range.end, session.client.encoding)
		append(&outside, strings.concatenate({path, ": ", code[start:end]}))
	}
	if len(outside) != 1 || !strings.has_suffix(outside[0], strings.concatenate({library.file, ": ", library.name})) {
		report(session.client.t, loc, "expected the declaration of %s in %s, but found:\n%s", library.name, library.file, strings.join(outside[:], "\n"))
	}
	return inside[:]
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

position_in :: proc(client: ^Client, code: string, offset: int) -> lsp.Position {
	return text.position_at(code, text.line_starts(code), offset, client.encoding)
}
