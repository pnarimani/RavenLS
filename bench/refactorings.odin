package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "core:strings"
import "core:time"

REFACTORINGS_ANYWHERE :: Benchmark{"refactorings at any place of 5,000 lines", Latency{ANSWER_LIMIT, 2_000, refactorings_anywhere}}
REFACTORINGS_AFTER_EDIT :: Benchmark{"edit to refactorings of a selection", Latency{ANSWER_LIMIT, 500, refactorings_after_edit}}
REFACTORINGS_IN_A_LONG_PROCEDURE :: Benchmark{"edit to refactorings in a procedure of 600 lines", Latency{ANSWER_LIMIT, 200, refactorings_in_a_long_procedure}}
REFACTORINGS_OF_REPEATED_CODE :: Benchmark{"edit to refactorings of code written 600 times", Latency{ANSWER_LIMIT, 200, refactorings_of_repeated_code}}
REFACTORINGS_IN_A_TABLE :: Benchmark{"edit to refactorings in a table of 5,000 lines", Latency{ANSWER_LIMIT, 200, refactorings_in_a_table}}
REFACTORINGS_OF_A_VALUE_USED_OFTEN :: Benchmark{"edit to refactorings of a value used 8,000 times", Latency{30 * time.Millisecond, 100, refactorings_of_a_value_used_often}}

@(private = "file")
refactorings_anywhere :: proc(recorder: ^Recorder) {
	conversation: Conversation
	conversation.answers.wanted = `"jsonrpc"`
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, MORE_IMPORTS, MORE_CODE)
	defer end_conversation(&conversation)
	code := conversation.project.code
	places := make([]lsp.Range, 1_000)
	offset := 0
	for &place in places {
		offset = (offset + 7919) % len(code)
		start := offset
		for start < len(code) && !is_word_start(code, start) {
			start += 1
		}
		position := position_of(code, min(start, len(code) - 1))
		place = {position, position}
		free_all(context.temp_allocator)
	}
	for i := 0; next_sample(recorder); i += 1 {
		begin(recorder)
		ask_for_refactorings(&conversation, i, places[i % len(places)])
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
is_word_start :: proc(code: string, offset: int) -> bool {
	switch code[offset] {
	case 'a' ..= 'z', 'A' ..= 'Z':
		return offset == 0 || code[offset - 1] == ' ' || code[offset - 1] == '(' || code[offset - 1] == '\t' || code[offset - 1] == '.'
	}
	return false
}

@(private = "file")
refactorings_after_edit :: proc(recorder: ^Recorder) {
	edit_and_refactor(recorder, MORE_CODE, "camera.position, target", len("camera.position"), "Extract variable")
}

@(private = "file")
refactorings_in_a_long_procedure :: proc(recorder: ^Recorder) {
	LINE :: "\ttotal = total + len(\"line\") * total\n"
	code := strings.concatenate({MORE_CODE, "count_for_long :: proc() -> int {\n\ttotal := 0\n", strings.repeat(LINE, 600), "\tscaled := total * 3\n\treturn scaled\n}\n"})
	edit_and_refactor(recorder, code, "total * 3", len("total * 3"), "Extract variable")
}

@(private = "file")
refactorings_of_repeated_code :: proc(recorder: ^Recorder) {
	LINE :: "\tprint(total * 3 + len(\"line\"))\n"
	code := strings.concatenate({MORE_CODE, "print_often :: proc(total: int) {\n", strings.repeat(LINE, 600), "}\nprint :: proc(value: int) {}\n"})
	edit_and_refactor(recorder, code, "total * 3 + len(\"line\")", len("total * 3 + len(\"line\")"), "replace 600 occurrences")
}

@(private = "file")
refactorings_in_a_table :: proc(recorder: ^Recorder) {
	code := strings.concatenate({MORE_CODE, "Cell :: struct {x, y: int}\nCELLS := [?]Cell{\n", strings.repeat("\t{0, 1},\n", 5_000), "}\n"})
	edit_and_refactor(recorder, code, "0, 1},\n}", 1, "replace 5000 occurrences")
}

@(private = "file")
refactorings_of_a_value_used_often :: proc(recorder: ^Recorder) {
	code := strings.concatenate({MORE_CODE, "use_often :: proc(seed: int) {\n\twidth := seed\n", strings.repeat("\tprint(width)\n", 8_000), "}\nprint :: proc(value: int) {}\n"})
	edit_and_refactor(recorder, code, "width := seed", len("width"), "Inline variable")
}

@(private = "file")
edit_and_refactor :: proc(recorder: ^Recorder, more_code, place: string, length: int, wanted: string) {
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, MORE_IMPORTS, more_code)
	defer end_conversation(&conversation)
	conversation.answers.wanted = wanted
	code := conversation.project.code
	start := strings.last_index(code, place)
	range := lsp.Range{position_of(code, start), position_of(code, start + length)}
	edited := position_of(code, strings.last_index(code, "\tother := table"))
	for version := 1; next_sample(recorder); version += 1 {
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{edited, {edited.line, 0 if is_insertion else 1}},
			text  = "\t" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{conversation.uri, version}, {change}}, context.temp_allocator)
		found := conversation.answers.count
		begin(recorder)
		server.post(conversation.running, edit)
		ask_for_refactorings(&conversation, version, range)
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		free_all(context.temp_allocator)
	}
}

@(private = "file")
ask_for_refactorings :: proc(conversation: ^Conversation, id: int, range: lsp.Range) {
	params := lsp.Code_Action_Params {
		text_document = {conversation.uri},
		range         = range,
	}
	params.ctx.only = {lsp.REFACTOR_EXTRACT, lsp.REFACTOR_INLINE}
	server.post(conversation.running, lsp.encode_request(i64(id), "textDocument/codeAction", params, context.temp_allocator))
}
