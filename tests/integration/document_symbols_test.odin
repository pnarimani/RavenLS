package integration_tests

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:testing"

@(private = "file")
Outline_Check :: struct {
	t:     ^testing.T,
	path:  string,
	code:  string,
	lines: []i32,
	count: int,
}

@(private = "file")
check_symbols :: proc(check: ^Outline_Check, symbols: []lsp.Document_Symbol, parent_start, parent_end: int) {
	for symbol in symbols {
		start := text.offset_at(check.code, check.lines, symbol.range.start, .Utf8)
		end := text.offset_at(check.code, check.lines, symbol.range.end, .Utf8)
		name_start := text.offset_at(check.code, check.lines, symbol.selection_range.start, .Utf8)
		name_end := text.offset_at(check.code, check.lines, symbol.selection_range.end, .Utf8)
		is_nested := parent_start <= start && start <= name_start && name_start < name_end && name_end <= end && end <= parent_end
		testing.expectf(check.t, is_nested, "%s: %q leaves its parent", check.path, symbol.name)
		if symbol.kind != .Namespace {
			testing.expect_value(check.t, check.code[name_start:name_end], symbol.name)
		}
		check.count += 1
		check_symbols(check, symbol.children, start, end)
	}
}

@(test)
outlines_of_real_libraries_are_complete_and_nested :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client, files := start_for_real_code(t)
	defer testkit.disconnect(client)
	total := 0
	for file in files {
		symbols, _ := testkit.request_result(client, "textDocument/documentSymbol", lsp.Text_Document_Params{{file.uri}}, []lsp.Document_Symbol)
		check := Outline_Check{t, file.path, file.code, text.line_starts(file.code), 0}
		check_symbols(&check, symbols, 0, len(file.code))
		total += check.count
	}
	testing.expectf(t, total > 5_000, "only %d symbols were found", total)
}
