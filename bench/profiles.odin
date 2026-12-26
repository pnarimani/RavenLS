package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "../tests/testkit"
import "core:strings"
import "core:time"

HOVER_IN_EXCLUDED_CODE :: Benchmark{"edit to hover in a file the target skips", Latency{QUICK_LIMIT, 500, hover_in_excluded_code}}
COMPLETE_IN_EXCLUDED_CODE :: Benchmark{"edit to completion in a file the target skips", Latency{QUICK_LIMIT, 500, complete_in_excluded_code}}
COMPLETE_A_NAME_IN_EXCLUDED_CODE :: Benchmark{"edit to completion of a name in a skipped file", Latency{QUICK_LIMIT, 500, complete_a_name_in_excluded_code}}
FIRST_HOVER_IN_EXCLUDED_CODE :: Benchmark{"first hover in a file the target skips", Latency{ANSWER_LIMIT, 5, hover_first_in_excluded_code}}
EXCLUDED_CODE_WITH_LOW_MEMORY :: Benchmark{"edit to hover in a skipped file, memory low", Latency{20 * time.Millisecond, 500, hover_in_excluded_code_with_low_memory}}
HOVER_IN_A_SKIPPED_BRANCH :: Benchmark{"edit to hover in a branch the target skips", Latency{QUICK_LIMIT, 500, hover_in_a_skipped_branch}}
TOKENS_WITH_SKIPPED_BRANCHES :: Benchmark{"edit to tokens of 5,000 lines with branches", Latency{20 * time.Millisecond, 200, colour_with_skipped_branches}}

@(private = "file")
PROFILES :: `"target": "darwin_arm64", "profiles": {"shipped": {"target": "windows_amd64"}}`

@(private = "file")
EXCLUDED_PATH :: "skipped/window_windows.odin"

@(private = "file")
EXCLUDED_CODE :: `
draw_window :: proc(camera: rl.Camera3D) {
	rl.DrawCubeV(camera.position, camera.target, rl.RED)
	place := camera.pos
}

name_it :: proc() {
	s
}
`

@(private = "file")
excluded_code :: proc() -> string {
	code := real_code()
	first_import := strings.index(code, "\nimport ")
	return strings.concatenate({code[:first_import], "\nimport rl \"vendor:raylib\"", code[first_import:], EXCLUDED_CODE})
}

@(private = "file")
BRANCH_CODE :: `
when ODIN_OS == .Windows {
	draw_window :: proc(camera: rl.Camera3D) {
		rl.DrawCubeV(camera.position, camera.target, rl.RED)
	}
}
`

@(private = "file")
Asked :: struct {
	path:   string,
	method: string,
	at:     string,
	wanted: string,
}

@(private = "file")
open_skipped :: proc(conversation: ^Conversation, asked: Asked, is_low_memory := false, is_own := false) -> (uri, code: string, is_open: bool) {
	others := []testkit.Project_File{{path = EXCLUDED_PATH, source = {text = excluded_code()}}}
	is_open = begin_conversation(conversation, features.ALL, more_code = BRANCH_CODE, settings = PROFILES, others = others, is_low_memory = is_low_memory, is_own = is_own)
	if asked.path == "" {
		return conversation.uri, conversation.project.code, is_open
	}
	uri = strings.concatenate({"file://", testkit.path_in(conversation.project.directory, asked.path)})
	code = excluded_code()
	conversation.other = uri
	server.post(conversation.running, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 0, code}}))
	return
}

@(private = "file")
ask_at :: proc(conversation: ^Conversation, uri: string, id: int, method: string, position: lsp.Position) {
	params := lsp.Text_Document_Position_Params{{uri}, position}
	server.post(conversation.running, lsp.encode_request(i64(id), method, params, context.temp_allocator))
}

@(private = "file")
edit_and_ask_in_skipped :: proc(recorder: ^Recorder, asked: Asked, is_low_memory := false) {
	conversation: Conversation
	uri, code, is_open := open_skipped(&conversation, asked, is_low_memory)
	defer end_conversation(&conversation)
	recorder.is_failed ||= !is_open
	conversation.answers.wanted = asked.wanted
	offset := strings.last_index(code, asked.at) + len(asked.at)
	cursor := position_of(code, offset)
	for version := 1; next_sample(recorder); version += 1 {
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{{cursor.line - 1, 0}, {cursor.line - 1, 0 if is_insertion else 1}},
			text  = "\t" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{uri, version}, {change}}, context.temp_allocator)
		found := conversation.answers.count
		begin(recorder)
		server.post(conversation.running, edit)
		ask_at(&conversation, uri, version, asked.method, cursor)
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		free_all(context.temp_allocator)
	}
}

@(private = "file")
HOVER_IN_FILE :: Asked{EXCLUDED_PATH, "textDocument/hover", "rl.DrawCu", "DrawCubeV"}

hover_in_excluded_code :: proc(recorder: ^Recorder) {
	edit_and_ask_in_skipped(recorder, HOVER_IN_FILE)
}

complete_in_excluded_code :: proc(recorder: ^Recorder) {
	edit_and_ask_in_skipped(recorder, {EXCLUDED_PATH, "textDocument/completion", "place := camera.pos", `"position"`})
}

complete_a_name_in_excluded_code :: proc(recorder: ^Recorder) {
	edit_and_ask_in_skipped(recorder, {EXCLUDED_PATH, "textDocument/completion", "\n\ts", `"sbprint"`})
}

hover_in_excluded_code_with_low_memory :: proc(recorder: ^Recorder) {
	edit_and_ask_in_skipped(recorder, HOVER_IN_FILE, true)
}

hover_in_a_skipped_branch :: proc(recorder: ^Recorder) {
	edit_and_ask_in_skipped(recorder, {"", "textDocument/hover", "\t\trl.DrawCu", "DrawCubeV"})
}

hover_first_in_excluded_code :: proc(recorder: ^Recorder) {
	for next_sample(recorder) {
		conversation := new(Conversation)
		uri, code, is_open := open_skipped(conversation, HOVER_IN_FILE, is_own = true)
		recorder.is_failed ||= !is_open
		conversation.answers.wanted = HOVER_IN_FILE.wanted
		cursor := position_of(code, strings.last_index(code, HOVER_IN_FILE.at) + len(HOVER_IN_FILE.at))
		time.sleep(200 * time.Millisecond)
		found := conversation.answers.count
		begin(recorder)
		ask_at(conversation, uri, 1, HOVER_IN_FILE.method, cursor)
		recorder.is_failed ||= !wait_for_answer(conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		end_conversation(conversation)
	}
}

colour_with_skipped_branches :: proc(recorder: ^Recorder) {
	conversation: Conversation
	_, code, is_open := open_skipped(&conversation, {})
	defer end_conversation(&conversation)
	recorder.is_failed ||= !is_open
	conversation.answers.wanted = `"data"`
	edited := position_of(code, strings.last_index(code, "\t\trl.DrawCu"))
	for version := 1; next_sample(recorder); version += 1 {
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{edited, {edited.line, 0 if is_insertion else 1}},
			text  = "\t" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{conversation.uri, version}, {change}}, context.temp_allocator)
		question := lsp.encode_request(i64(version), "textDocument/semanticTokens/full", lsp.Text_Document_Params{{conversation.uri}}, context.temp_allocator)
		found := conversation.answers.count
		begin(recorder)
		server.post(conversation.running, edit)
		server.post(conversation.running, question)
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		free_all(context.temp_allocator)
	}
}
