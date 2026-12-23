package testkit

import "../../src/lsp"
import "../../src/text"
import "core:fmt"
import "core:strings"
import "core:time"

expect_symbol_search :: proc(client: ^Client, query: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	deadline := time.time_add(time.now(), SEARCH_PATIENCE)
	for {
		found, is_answered := search_symbols(client, query)
		wanted := strings.join(expected, "\n")
		actual := strings.join(found, "\n")
		if !is_answered || wanted == actual {
			return
		}
		if time.diff(time.now(), deadline) <= 0 {
			report(client.t, loc, "%q finds something else.\n--- expected\n%s\n--- actual\n%s", query, wanted, actual)
			return
		}
		time.sleep(5 * time.Millisecond)
	}
}

@(private = "file")
SEARCH_PATIENCE :: 5 * time.Second

@(private = "file")
search_symbols :: proc(client: ^Client, query: string) -> (lines: []string, ok: bool) {
	symbols := request_result(client, "workspace/symbol", lsp.Workspace_Symbol_Params{query}, []lsp.Workspace_Symbol) or_return
	lines = make([]string, len(symbols))
	for symbol, i in symbols {
		path := document_path(client, symbol.location.uri)
		code := read_file("/", path) if strings.has_prefix(path, "/") else code_at(client, path)
		starts := text.line_starts(code)
		start := text.offset_at(code, starts, symbol.location.range.start, client.encoding)
		end := text.offset_at(code, starts, symbol.location.range.end, client.encoding)
		kind := strings.to_lower(fmt.aprint(symbol.kind))
		tag := " (deprecated)" if len(symbol.tags) > 0 else ""
		position := "" if code[start:end] == symbol.name else fmt.aprintf(" at %q", code[start:end])
		lines[i] = fmt.aprintf("%s %s.%s%s%s", kind, symbol.container_name, symbol.name, tag, position)
	}
	return lines, true
}
