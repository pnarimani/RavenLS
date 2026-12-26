package session

import "../../src/lsp"
import "../../src/workspace"
import "core:fmt"
import "core:strings"
import "core:time"

Reading :: struct {
	open, hover, definition, jump, cursor: ^Action,
}

read_files :: proc(editor: ^Editor, reading: Reading, paths: []string, names_per_file: int) {
	server := editor.server
	for path in paths {
		started := time.tick_now()
		document := open_document(editor, path)
		id := ask_for_colours(document)
		ask_for_decorations(document, 0)
		coloured, _ := wait_for_reply(server, id)
		if reading.open != nil {
			record(reading.open, elapsed_since(coloured, started), is_filled(coloured))
		}
		wait_for_everything(server)
		for name in names_in(code_of(document), names_per_file, context.allocator) {
			started = time.tick_now()
			bulb := ask_for_actions(document, name.offset)
			ask_at(document, "textDocument/documentHighlight", name.offset)
			lit, _ := wait_for_reply(server, bulb)
			record(reading.cursor, elapsed_since(lit, started), is_answered(lit))

			started = time.tick_now()
			hovered, _ := wait_for_reply(server, ask_at(document, "textDocument/hover", name.offset))
			if !is_filled(hovered) {
				keep_example(reading.hover, path, name.text, hovered)
			}
			record(reading.hover, elapsed_since(hovered, started), is_filled(hovered))

			started = time.tick_now()
			found, _ := wait_for_reply(server, ask_at(document, "textDocument/definition", name.offset))
			if !is_filled(found) {
				keep_example(reading.definition, path, name.text, found)
			}
			record(reading.definition, elapsed_since(found, started), is_filled(found))
			if uri := text_after(found.body, `ri":"`, '"'); reading.jump != nil && uri != "" && uri != document.uri {
				jump(editor, reading.jump, uri, found, started)
			}
			wait_for_everything(server)
			free_all(context.temp_allocator)
		}
		close_document(document)
	}
}

@(private = "file")
jump :: proc(editor: ^Editor, action: ^Action, uri: string, found: Reply, started: time.Tick) {
	path, _ := workspace.path_from_uri(uri, context.temp_allocator)
	line := 0
	if after := text_after(found.body, `"line":`, ','); after != "" {
		for digit in after {
			line = line * 10 + int(digit - '0')
		}
	}
	document := open_document(editor, path)
	offset := int(document.buffer.lines[min(line, len(document.buffer.lines) - 1)])
	coloured, _ := wait_for_reply(editor.server, ask_for_colours_on_screen(document, offset))
	record(action, elapsed_since(coloured, started), is_filled(coloured))
	wait_for_everything(editor.server)
	close_document(document)
}

make_mistakes :: proc(editor: ^Editor, shown, gone: ^Action, path: string, count: int) {
	server := editor.server
	document := open_document(editor, path)
	defer close_document(document)
	_, _ = wait_for_problems(server, document.uri, 1, "oops_", false)
	wait_for_everything(server)
	for statement, i in statements_in(code_of(document), count, context.allocator) {
		mistake := fmt.aprintf("oops_%d()\n\t", i)
		for letter, k in mistake {
			if k > 0 {
				time.sleep(BETWEEN_KEYS)
			}
			started := time.tick_now()
			replace(document, statement.start + k, statement.start + k, fmt.tprint(letter))
			if k == len(mistake) - 1 {
				arrived, is_shown := wait_for_problems(server, document.uri, document.version, mistake[:strings.index_byte(mistake, '(')], true)
				record(shown, time.tick_diff(started, arrived), is_shown)
			}
		}
		started := time.tick_now()
		replace(document, statement.start, statement.start + len(mistake), "")
		arrived, is_gone := wait_for_problems(server, document.uri, document.version, "oops_", false)
		record(gone, time.tick_diff(started, arrived), is_gone)
		free_all(context.temp_allocator)
	}
}

search_symbols :: proc(editor: ^Editor, action: ^Action, queries: []string) {
	for query in queries {
		for length in 1 ..= len(query) {
			started := time.tick_now()
			reply, _ := wait_for_reply(editor.server, ask(editor.server, "workspace/symbol", lsp.Workspace_Symbol_Params{query[:length]}))
			is_right := is_filled(reply) && (length < len(query) || strings.contains(reply.body, strings.concatenate({`"name":"`, query, `"`}, context.temp_allocator)))
			if !is_right {
				keep_example(action, query[:length], query, reply)
			}
			record(action, elapsed_since(reply, started), is_right)
			forget_replies(editor.server)
			time.sleep(BETWEEN_KEYS)
		}
	}
}

Declaration :: struct {
	path, name:   string,
	fewest_files: int,
}

find_and_rename :: proc(editor: ^Editor, find, rename: ^Action, declarations: []Declaration) {
	server := editor.server
	for declaration in declarations {
		document := open_document(editor, declaration.path)
		beginning := strings.concatenate({"\n", declaration.name, " ::"}, context.temp_allocator)
		offset := strings.index(code_of(document), beginning) + 1
		fmt.assertf(offset > 0, "%s has no %q", declaration.path, beginning)
		wait_for_everything(server)

		params := lsp.Reference_Params{text_document = {document.uri}, position = position_in(document, offset)}
		params.ctx.include_declaration = true
		started := time.tick_now()
		found, _ := wait_for_reply(server, ask(server, "textDocument/references", params))
		record(find, elapsed_since(found, started), files_in(found) >= declaration.fewest_files)
		if files_in(found) < declaration.fewest_files {
			keep_example(find, declaration.path, declaration.name, found)
		}
		if rename != nil {
			started = time.tick_now()
			new_name := strings.concatenate({declaration.name, "_Renamed"}, context.temp_allocator)
			renamed, _ := wait_for_reply(server, ask(server, "textDocument/rename", lsp.Rename_Params{{document.uri}, position_in(document, offset), new_name}))
			record(rename, elapsed_since(renamed, started), files_in(renamed) >= declaration.fewest_files)
			if files_in(renamed) < declaration.fewest_files {
				keep_example(rename, declaration.path, declaration.name, renamed)
			}
		}
		wait_for_everything(server)
		close_document(document)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
files_in :: proc(reply: Reply) -> int {
	files := make(map[string]struct {}, context.temp_allocator)
	rest := reply.body
	for {
		start := strings.index(rest, `"file://`)
		if start < 0 {
			return len(files)
		}
		rest = rest[start + 1:]
		end := strings.index_byte(rest, '"')
		files[rest[:end]] = {}
		rest = rest[end + 1:]
	}
}

format_untidy_files :: proc(editor: ^Editor, action: ^Action, paths: []string) {
	for path in paths {
		document := open_document(editor, path)
		untidy, _ := strings.replace_all(code_of(document), "\n\t", "\n  ", context.temp_allocator)
		wait_for_everything(editor.server)
		started := time.tick_now()
		replace(document, 0, len(code_of(document)), untidy)
		reply, _ := wait_for_reply(editor.server, ask(editor.server, "textDocument/formatting", lsp.Document_Formatting_Params{{document.uri}, {4, false}}))
		record(action, elapsed_since(reply, started), is_filled(reply))
		wait_for_everything(editor.server)
		close_document(document)
		free_all(context.temp_allocator)
	}
}
