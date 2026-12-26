package bench

import "../src/lsp"
import "../src/workspace"
import "core:fmt"
import "core:strings"
import "core:time"

Question :: proc(document: ^Document, offset: int) -> i64

ask_after_edits :: proc(editor: ^Editor, action: ^Action, question: Question, places: []Place, times: int) {
	for place in places {
		document := open_document(editor, place.path)
		offset := offset_of(document, place)
		line := strings.last_index_byte(code_of(document)[:offset], '\n') + 1
		wait_for_everything(editor.server)
		for _ in 0 ..< times {
			started := time.tick_now()
			replace(document, line, line, "\n")
			reply, _ := wait_for_reply(editor.server, question(document, offset + 1))
			record_answer(action, elapsed_since(reply, started), is_filled(reply), place, reply)
			replace(document, line, line + 1, "")
			wait_for_everything(editor.server)
		}
		close_document(document)
		free_all(context.temp_allocator)
	}
}

ask_for_hover :: proc(document: ^Document, offset: int) -> i64 {
	return ask_at(document, "textDocument/hover", offset)
}

ask_for_definition :: proc(document: ^Document, offset: int) -> i64 {
	return ask_at(document, "textDocument/definition", offset)
}

ask_for_light_bulb :: proc(document: ^Document, offset: int) -> i64 {
	ask_for_decorations(document, offset)
	return ask_for_actions(document, offset)
}

open_files :: proc(editor: ^Editor, action: ^Action, path: string, times: int) {
	for _ in 0 ..< times {
		started := time.tick_now()
		document := open_document(editor, path)
		id := ask_for_colours(document)
		ask_for_decorations(document, 0)
		coloured, _ := wait_for_reply(editor.server, id)
		record_answer(action, elapsed_since(coloured, started), is_filled(coloured), {path = path}, coloured)
		wait_for_everything(editor.server)
		close_document(document)
		free_all(context.temp_allocator)
	}
}

go_to_definitions :: proc(editor: ^Editor, action: ^Action, place: Place, times: int) {
	document := open_document(editor, place.path)
	defer close_document(document)
	wait_for_everything(editor.server)
	for _ in 0 ..< times {
		started := time.tick_now()
		found, _ := wait_for_reply(editor.server, ask_for_definition(document, offset_of(document, place)))
		path, is_path := workspace.path_from_uri(text_after(found.body, `ri":"`, '"'), context.temp_allocator)
		if !is_path {
			record_answer(action, elapsed_since(found, started), false, place, found)
			continue
		}
		target := open_document(editor, path)
		coloured, _ := wait_for_reply(editor.server, ask_for_colours_on_screen(target, strings.index(code_of(target), place.name)))
		record_answer(action, elapsed_since(coloured, started), is_filled(coloured), place, coloured)
		wait_for_everything(editor.server)
		close_document(target)
		free_all(context.temp_allocator)
	}
}

make_mistakes :: proc(editor: ^Editor, shown, gone: ^Action, place: Place, times: int) {
	server := editor.server
	document := open_document(editor, place.path)
	defer close_document(document)
	start := offset_of(document, place)
	_, _ = wait_for_problems(server, document.uri, 1, "oops_", false)
	for i in 0 ..< times {
		name := fmt.tprintf("oops_%d", i)
		mistake := strings.concatenate({name, "()\n\t"}, context.temp_allocator)
		started: time.Tick
		for k in 0 ..< len(mistake) {
			time.sleep(BETWEEN_KEYS)
			started = time.tick_now()
			replace(document, start + k, start + k, mistake[k:k + 1])
		}
		arrived, is_shown := wait_for_problems(server, document.uri, document.version, name, true)
		record(shown, time.tick_diff(started, arrived), is_shown)
		started = time.tick_now()
		replace(document, start, start + len(mistake), "")
		is_gone: bool
		arrived, is_gone = wait_for_problems(server, document.uri, document.version, "oops_", false)
		record(gone, time.tick_diff(started, arrived), is_gone)
		free_all(context.temp_allocator)
	}
}

search_symbols :: proc(editor: ^Editor, action: ^Action, queries: []string, times: int) {
	for _ in 0 ..< times {
		for query in queries {
			started := time.tick_now()
			reply, _ := wait_for_reply(editor.server, ask(editor.server, "workspace/symbol", lsp.Workspace_Symbol_Params{query}))
			record_answer(action, elapsed_since(reply, started), is_filled(reply), {name = query}, reply)
			forget_replies(editor.server)
			free_all(context.temp_allocator)
		}
	}
}

find_uses :: proc(editor: ^Editor, action: ^Action, place: Place, new_name := "") {
	document := open_document(editor, place.path)
	defer close_document(document)
	position := position_in(document, offset_of(document, place))
	wait_for_everything(editor.server)
	started := time.tick_now()
	id: i64
	if new_name == "" {
		params := lsp.Reference_Params{text_document = {document.uri}, position = position}
		params.ctx.include_declaration = true
		id = ask(editor.server, "textDocument/references", params)
	} else {
		id = ask(editor.server, "textDocument/rename", lsp.Rename_Params{{document.uri}, position, new_name})
	}
	reply, _ := wait_for_reply(editor.server, id)
	record_answer(action, elapsed_since(reply, started), files_in(reply) >= MOST_USED_FILES, place, reply)
	wait_for_everything(editor.server)
	free_all(context.temp_allocator)
}

@(private = "file")
files_in :: proc(reply: Reply) -> int {
	files := make(map[string]struct {}, context.temp_allocator)
	rest := reply.body
	for part in strings.split_iterator(&rest, `"uri":"`) {
		if strings.has_prefix(part, "file://") {
			files[part[:strings.index_byte(part, '"')]] = {}
		}
	}
	return len(files)
}

format_files :: proc(editor: ^Editor, action: ^Action, path: string, times: int) {
	for _ in 0 ..< times {
		document := open_document(editor, path)
		untidy, _ := strings.replace_all(code_of(document), "\n\t", "\n  ", context.temp_allocator)
		wait_for_everything(editor.server)
		started := time.tick_now()
		replace(document, 0, len(code_of(document)), untidy)
		reply, _ := wait_for_reply(editor.server, ask(editor.server, "textDocument/formatting", lsp.Document_Formatting_Params{{document.uri}, {4, false}}))
		record_answer(action, elapsed_since(reply, started), is_filled(reply), {path = path}, reply)
		wait_for_everything(editor.server)
		close_document(document)
		free_all(context.temp_allocator)
	}
}
