package bench

import "../src/features"
import "../src/features/invert_if"
import "../src/request"
import "core:strings"
import "core:time"

@(private = "file")
OFFER_LIMIT :: 2 * time.Millisecond

IF_ACTIONS_AFTER_EDIT :: Benchmark{"edit to the actions of an if", Latency{ANSWER_LIMIT, 500, if_actions_after_edit}}
IF_ACTIONS_UNDER_CURSOR :: Benchmark{"cursor move to the inversions of an if", Latency{OFFER_LIMIT, 500, if_actions_under_cursor}}
IF_ACTIONS_IN_A_LONG_PROCEDURE :: Benchmark{"cursor move to the inversions of an if in a long procedure", Latency{OFFER_LIMIT, 500, if_actions_in_a_long_procedure}}

@(private = "file")
SWAP_TITLE :: "Invert if and swap the branches"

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
	edit_and_ask(recorder, &conversation, "textDocument/codeAction", strings.index(conversation.project.code, "if camera.fovy") + 1, SWAP_TITLE)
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

@(private = "file")
ask_about_if :: proc(recorder: ^Recorder, more_code, place: string) {
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, []request.Feature{invert_if.FEATURE}, MORE_IMPORTS, more_code)
	defer end_conversation(&conversation)
	code := conversation.project.code
	cursor := position_of(code, strings.index(code, place) + 1)
	conversation.answers.wanted = SWAP_TITLE
	for id := 1; next_sample(recorder); id += 1 {
		found := conversation.answers.count
		begin(recorder)
		ask(&conversation, id, "textDocument/codeAction", cursor)
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		free_all(context.temp_allocator)
	}
}
