package bench

import "../src/features"
import "../src/features/invert_if"
import "../src/request"
import "core:strings"
import "core:time"

@(private = "file")
OFFER_LIMIT :: 2 * time.Millisecond

@(private = "file")
TITLE :: "Invert if"

IF_ACTIONS_AFTER_EDIT :: Benchmark{"edit to the actions of an if", Latency{ANSWER_LIMIT, 500, if_actions_after_edit}}
IF_ACTIONS_UNDER_CURSOR :: Benchmark{"cursor move to the inversions of an if", Latency{OFFER_LIMIT, 500, if_actions_under_cursor}}
IF_ACTIONS_IN_A_LONG_PROCEDURE :: Benchmark{"cursor move to the inversions of an if in a long procedure", Latency{OFFER_LIMIT, 500, if_actions_in_a_long_procedure}}

IF_ACTIONS_ON_LIBRARY_TYPES :: Benchmark{"cursor move to the inversions of an if that compares library types", Latency{ANSWER_LIMIT, 500, if_actions_on_library_types}}

IF_ACTIONS_BEFORE_MANY_LITERALS :: Benchmark{"cursor move to the inversions of an if in front of many literals", Latency{ANSWER_LIMIT, 500, if_actions_before_many_literals}}

if_actions_before_many_literals :: proc(recorder: ^Recorder) {
	lines := strings.repeat("\tuse_literal(Literal{total = 1})\n", 750)
	code := strings.concatenate({MORE_CODE, "Literal :: struct { total: int }\nuse_literal :: proc(value: Literal) {}\nliterals_for_inversion :: proc(count: int) {\n\tif total := count; total == 0 {\n\t\treturn\n\t}\n", lines, "}\n"})
	ask_about_if(recorder, code, "if total :=")
}

@(private = "file")
CODE_WITH_IF :: `
invert_for_answers :: proc(camera: rl.Camera3D, table: vk.Device_VTable, count: int) {
	for i in 0 ..< count {
		if camera.fovy > 1 && i <= count {
			position := camera.position
			rl.DrawCubeV(position, target, rl.RED)
			other_bits := hlsl.asint(position)
		}
	}
}
`

if_actions_after_edit :: proc(recorder: ^Recorder) {
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, MORE_IMPORTS, strings.concatenate({MORE_CODE, CODE_WITH_IF}))
	defer end_conversation(&conversation)
	edit_and_ask(recorder, &conversation, "textDocument/codeAction", strings.index(conversation.project.code, "if camera.fovy") + 1, TITLE)
}

if_actions_under_cursor :: proc(recorder: ^Recorder) {
	ask_about_if(recorder, strings.concatenate({MORE_CODE, CODE_WITH_IF}), "if camera.fovy")
}

if_actions_in_a_long_procedure :: proc(recorder: ^Recorder) {
	LINE :: "\t\ttotal = total + 1\n"
	lines := strings.repeat(LINE, 750)
	code := strings.concatenate({MORE_CODE, "count_for_inversion :: proc(total: int) {\n\ttotal := total\n\tfor total < 10 {\n", lines, "\t\tif total > 2 {\n", lines, "\t\t}\n\t}\n}\n"})
	ask_about_if(recorder, code, "if total > 2")
}

if_actions_on_library_types :: proc(recorder: ^Recorder) {
	code := strings.concatenate({MORE_CODE, "compare_for_inversion :: proc(info: ^runtime.Type_Info, length: uintptr) {\n\tif info.size > 0 && length > uintptr(max(int) / info.size) {\n\t\tunknown_sizes()\n\t}\n}\n"})
	ask_about_if(recorder, code, "if info.size", MORE_IMPORTS + "import \"base:runtime\"\n")
}

@(private = "file")
ask_about_if :: proc(recorder: ^Recorder, more_code, place: string, more_imports := MORE_IMPORTS) {
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, []request.Feature{invert_if.FEATURE}, more_imports, more_code)
	defer end_conversation(&conversation)
	code := conversation.project.code
	cursor := position_of(code, strings.index(code, place) + 1)
	conversation.answers.wanted = TITLE
	edited := position_of(code, strings.last_index(code, "\tother := table"))
	for version := 1; next_sample(recorder); version += 1 {
		type_tab(&conversation, edited, version)
		ask(&conversation, 2 * version, "textDocument/codeAction", {})
		recorder.is_failed ||= !wait_for_answer(&conversation)
		found := conversation.answers.count
		begin(recorder)
		ask(&conversation, 2 * version + 1, "textDocument/codeAction", cursor)
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		free_all(context.temp_allocator)
	}
}
