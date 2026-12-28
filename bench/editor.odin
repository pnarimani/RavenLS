package bench

import "../src/features"
import "../src/lsp"
import "../src/machine"
import "../src/request"
import "../src/services"
import "../src/text"
import "../tests/probes/index_methods"
import "../tests/testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
WAIT_LIMIT :: 10 * time.Minute

Editor :: struct {
	chosen:      Workspace,
	client:      ^testkit.Client,
	tester:      testing.T,
	directory:   string,
	document:    string,
	original:    string,
	before:      string,
	after:       string,
	line:        int,
	current:     string,
	version:     int,
	failure:     string,
	index_cache: string,
}

open_editor :: proc(chosen: Workspace) -> ^Editor {
	editor := new(Editor)
	editor.chosen = chosen
	editor.directory = directory_of_workspace(chosen)
	editor.document = chosen.document
	path, _ := os.join_path({editor.directory, chosen.document}, context.allocator)
	data, error := os.read_entire_file(path, context.allocator)
	if error != nil {
		editor.failure = fmt.aprintf("could not read %s", path)
		return editor
	}
	editor.original = string(data)
	at := strings.index(editor.original, chosen.edits.anchor)
	if at < 0 {
		editor.failure = fmt.aprintf("%s has no line %q", path, chosen.edits.anchor)
		return editor
	}
	at += len(chosen.edits.anchor)
	editor.before = editor.original[:at]
	editor.after = editor.original[at:]
	editor.line = strings.count(editor.before, "\n")
	return editor
}

start_server :: proc(editor: ^Editor) {
	options := testkit.default_options()
	options.features = slice.concatenate([][]request.Feature{features.ALL, {{methods = index_methods.METHODS}}})
	options.services = services.ALL
	options.worker_count = clamp(os.get_processor_core_count(), 2, 16)
	options.reader = machine.THIS
	options.index_cache = editor.index_cache
	editor.client = testkit.connect_in_process(&editor.tester, nil, options, editor.directory)
	if !testkit.initialize(editor.client, options) {
		editor.failure = "the server did not initialize"
	}
}

stop_server :: proc(editor: ^Editor) {
	testkit.disconnect(editor.client)
	editor.client = nil
}

open_document :: proc(editor: ^Editor, line: string) {
	editor.current = strings.clone(line)
	editor.version = 1
	testkit.open_document(editor.client, editor.document, strings.concatenate({editor.before, line, "\n", editor.after}))
}

whole_text :: proc(editor: ^Editor) -> string {
	return strings.concatenate({editor.before, editor.current, "\n", editor.after})
}

change_line :: proc(editor: ^Editor, line: string) -> (message: string) {
	editor.version += 1
	range := lsp.Range{{u32(editor.line), 0}, {u32(editor.line), u32(len(editor.current))}}
	change := lsp.Did_Change_Params{{testkit.uri_in(editor.client, editor.document), editor.version}, {{range, line}}}
	editor.current = strings.clone(line)
	return lsp.encode_notification("textDocument/didChange", change)
}

cursor_at_end :: proc(editor: ^Editor) -> lsp.Position {
	return {u32(editor.line), u32(len(editor.current))}
}

identifier :: proc(editor: ^Editor, document: string) -> lsp.Text_Document_Identifier {
	return {testkit.uri_in(editor.client, document)}
}

position_of :: proc(editor: ^Editor, code, wanted: string) -> (position: lsp.Position, found: bool) {
	at := strings.index(code, wanted)
	if at < 0 {
		return
	}
	lines := text.line_starts(code)
	return text.range_at(code, lines, at + 1, at + 1, editor.client.encoding).start, true
}

ask :: proc(editor: ^Editor, method: string, params: any) -> i64 {
	return testkit.send_request(editor.client, method, params)
}

answer_of :: proc(editor: ^Editor, id: i64) -> (result: string, arrived: time.Tick) {
	answer, answered := testkit.wait_for_answer(editor.client, id, WAIT_LIMIT)
	if !answered {
		editor.failure = "a request was not answered"
		return "", time.tick_now()
	}
	if answer.error != "" {
		editor.failure = fmt.aprintf("a request failed: %s", answer.error)
	}
	sync.guard(&editor.client.mutex)
	return answer.result, editor.client.answered_at[id]
}

call :: proc(editor: ^Editor, method: string, params: any) -> string {
	result, _ := answer_of(editor, ask(editor, method, params))
	return strings.clone(result)
}

begin_modifying :: proc(editor: ^Editor) {
	if os.remove(marker_of(editor.chosen)) != nil {
		editor.failure = "could not mark the workspace as modified"
	}
}

end_modifying :: proc(editor: ^Editor) {
	if os.write_entire_file(marker_of(editor.chosen), description_of(editor.chosen)) != nil {
		editor.failure = "could not mark the workspace as restored"
	}
}

wait_for_index :: proc(editor: ^Editor) {
	started := time.tick_now()
	for editor.failure == "" && call(editor, "test/isIndexComplete", struct {}{}) != "true" {
		if time.tick_since(started) > WAIT_LIMIT {
			editor.failure = "the index was never completed"
		}
		time.sleep(time.Millisecond)
	}
}

wait_for_mentions :: proc(editor: ^Editor, word: string, count: int) {
	started := time.tick_now()
	for editor.failure == "" {
		result := call(editor, "test/findMentions", index_methods.Text_Params{word})
		if strings.count(result, `"file:`) >= count {
			return
		}
		if time.tick_since(started) > WAIT_LIMIT {
			editor.failure = fmt.aprintf("the index never found %d files with %s", count, word)
		}
		time.sleep(5 * time.Millisecond)
	}
}
