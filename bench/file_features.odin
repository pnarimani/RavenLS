package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "core:strings"
import "core:sync"
import "core:time"

DOCUMENT_SYMBOLS :: Benchmark{"edit to outline", Latency{5 * time.Millisecond, 1_000, edit_to_outline}}
FOLDING :: Benchmark{"edit to folding ranges", Latency{5 * time.Millisecond, 1_000, edit_to_folds}}
SELECTIONS :: Benchmark{"edit to selection range", Latency{5 * time.Millisecond, 1_000, edit_to_selection}}
LINKS :: Benchmark{"edit to document links", Latency{5 * time.Millisecond, 1_000, edit_to_links}}
IMPORT_ACTIONS :: Benchmark{"edit to import actions", Latency{5 * time.Millisecond, 1_000, edit_to_import_actions}}

@(private = "file")
URI :: "file:///bench.odin"

edit_to_outline :: proc(recorder: ^Recorder) {
	time_answers_after_edits(recorder, "textDocument/documentSymbol", lsp.Text_Document_Params{{URI}}, 50_000)
}

edit_to_folds :: proc(recorder: ^Recorder) {
	time_answers_after_edits(recorder, "textDocument/foldingRange", lsp.Text_Document_Params{{URI}}, 20_000)
}

edit_to_selection :: proc(recorder: ^Recorder) {
	time_answers_after_edits(recorder, "textDocument/selectionRange", lsp.Selection_Range_Params{{URI}, {{3_000, 3}}}, 200)
}

edit_to_links :: proc(recorder: ^Recorder) {
	time_answers_after_edits(recorder, "textDocument/documentLink", lsp.Text_Document_Params{{URI}}, 300)
}

edit_to_import_actions :: proc(recorder: ^Recorder) {
	time_answers_after_edits(recorder, "textDocument/codeAction", lsp.Code_Action_Params{text_document = {URI}, range = {{3_000, 3}, {3_000, 3}}}, 100)
}

@(private = "file")
time_answers_after_edits :: proc(recorder: ^Recorder, method: string, params: any, min_length: int) {
	Answers :: struct {
		arrived:   sync.Sema,
		length:    int,
		is_failed: bool,
	}
	answers: Answers
	take_answer :: proc(data: rawptr, body: string) {
		if !strings.contains(body[:min(len(body), 64)], `"id"`) {
			return
		}
		answers := (^Answers)(data)
		answers.length = len(body)
		answers.is_failed ||= strings.contains(body[:min(len(body), 64)], `"error"`)
		sync.post(&answers.arrived)
	}
	running := server.start({features.ALL, nil, 8, {&answers, take_answer}})
	defer server.finish(running)

	code := real_code()
	before_cursor := code[:strings.index(code, TYPED_AFTER) + len(TYPED_AFTER)]
	line := u32(strings.count(before_cursor, "\n"))
	initialize: lsp.Initialize_Params
	initialize.capabilities.text_document.document_symbol.hierarchical = true
	server.post(running, lsp.encode_request(i64(0), "initialize", initialize))
	recorder.is_failed ||= !sync.wait_with_timeout(&answers.arrived, 5 * time.Second)
	server.post(running, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{URI, "odin", 0, code}}))

	for version := 1; next_sample(recorder); version += 1 {
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{{line, 0}, {line, 0 if is_insertion else 1}},
			text  = "x" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{URI, version}, {change}}, context.temp_allocator)
		question := lsp.encode_request(i64(version), method, params, context.temp_allocator)
		begin(recorder)
		server.post(running, edit)
		server.post(running, question)
		recorder.is_failed ||= !sync.wait_with_timeout(&answers.arrived, 5 * time.Second)
		end(recorder)
		recorder.is_failed ||= answers.is_failed || answers.length < min_length
		free_all(context.temp_allocator)
	}
}
