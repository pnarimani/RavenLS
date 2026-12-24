package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:fmt"
import "core:strings"

expect_symbols :: proc(target: Target, source: string, outline: string, is_open := true, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc, is_open = is_open)
	defer end_session(session)
	if !ok {
		return
	}
	params := lsp.Text_Document_Params{{uri_in(session.client, session.main.path)}}
	symbols, answered := request_result(session.client, "textDocument/documentSymbol", params, []lsp.Document_Symbol, loc)
	if !answered {
		return
	}
	code := session.main.source
	drawing := Outline_Drawing {
		session = &session,
		code    = code.text,
		lines   = text.line_starts(code.text),
		output  = strings.builder_make(),
		ranges  = make([dynamic]Marked_Range),
	}
	draw_symbols(&drawing, symbols, 0, {0, len(code.text)}, loc)
	expected := strings.trim_prefix(outline, "\n")
	actual := strings.to_string(drawing.output)
	if expected != actual {
		report(t, loc, "the outline is different.\n--- expected\n%s\n--- actual\n%s", expected, actual)
	}
	if len(code.ranges) > 0 {
		expected_ranges := render_markers(code)
		actual_ranges := render_markers({text = code.text, cursor = code.cursor, ranges = only_known_ranges(code.ranges, drawing.ranges[:])})
		if expected_ranges != actual_ranges {
			report(t, loc, "the symbols are somewhere else.\n--- expected\n%s\n--- actual\n%s", expected_ranges, actual_ranges)
		}
	}
}

@(private = "file")
Outline_Drawing :: struct {
	session: ^Session,
	code:    string,
	lines:   []i32,
	output:  strings.Builder,
	ranges:  [dynamic]Marked_Range,
}

@(private = "file")
draw_symbols :: proc(drawing: ^Outline_Drawing, symbols: []lsp.Document_Symbol, depth: int, parent: [2]int, loc: runtime.Source_Code_Location) {
	client := drawing.session.client
	for symbol in symbols {
		start := text.offset_at(drawing.code, drawing.lines, symbol.range.start, client.encoding)
		end := text.offset_at(drawing.code, drawing.lines, symbol.range.end, client.encoding)
		name_start := text.offset_at(drawing.code, drawing.lines, symbol.selection_range.start, client.encoding)
		name_end := text.offset_at(drawing.code, drawing.lines, symbol.selection_range.end, client.encoding)
		if start < parent[0] || end > parent[1] || name_start < start || name_end > end || name_start >= name_end {
			report(client.t, loc, "%q has a range outside of its parent, or a name outside of its range", symbol.name)
		}
		append(&drawing.ranges, Marked_Range{label = "symbol", start = start, end = end}, Marked_Range{label = "name", start = name_start, end = name_end})
		for _ in 0 ..< depth {
			strings.write_byte(&drawing.output, '\t')
		}
		kind := strings.to_lower(fmt.aprint(symbol.kind))
		fmt.sbprintf(&drawing.output, "%s %s", kind, symbol.name)
		if symbol.detail != "" {
			fmt.sbprintf(&drawing.output, ": %s", symbol.detail)
		}
		for tag in symbol.tags {
			fmt.sbprintf(&drawing.output, " (%s)", strings.to_lower(fmt.aprint(tag)))
		}
		strings.write_byte(&drawing.output, '\n')
		draw_symbols(drawing, symbol.children, depth + 1, {start, end}, loc)
	}
}

@(private = "file")
only_known_ranges :: proc(expected, actual: []Marked_Range) -> []Marked_Range {
	found := make([dynamic]Marked_Range)
	for range in expected {
		for candidate in actual {
			if candidate == range {
				append(&found, candidate)
				break
			}
		}
	}
	return found[:]
}
