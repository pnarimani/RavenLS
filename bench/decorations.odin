package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "core:fmt"
import "core:strings"
import "core:time"

TOKENS_OF_A_SCREEN :: Benchmark{"edit to semantic tokens of a screen", Latency{10 * time.Millisecond, 500, tokens_of_a_screen}}
TOKENS_OF_A_FILE :: Benchmark{"edit to semantic tokens of 5,000 lines", Latency{20 * time.Millisecond, 500, tokens_of_a_file}}
HINTS_OF_A_SCREEN :: Benchmark{"edit to inlay hints of a screen", Latency{10 * time.Millisecond, 500, hints_of_a_screen}}
HINTS_OF_EVERY_PLACE :: Benchmark{"edit to every inlay hint of a screen", Latency{10 * time.Millisecond, 500, hints_of_every_place}}
COMPLETE_WHILE_COLOURING :: Benchmark{"edit to completion while 5,000 lines are coloured", Latency{10 * time.Millisecond, 500, complete_while_colouring}}

@(private = "file")
SCREEN_LINES :: 60

@(private = "file")
TYPE_HINTS :: `"inlay_hints": {"declaration_types": true, "multiple_result_types": true, "loop_types": true}`

@(private = "file")
EVERY_HINT :: `"inlay_hints": {"declaration_types": true, "multiple_result_types": true, "loop_types": true, "return_names": true, "enum_values": true, "constant_values": true}`

@(private = "file")
HINTED_COPIES :: 50

@(private = "file")
HINTED_CODE :: `
Side_%[0]d :: enum {{
	Left,
	Right,
	Above = 10,
	Below,
}}

WIDTH_%[0]d :: 80

CELLS_%[0]d :: WIDTH_%[0]d * 60

measure_%[0]d :: proc(values: []int, sizes: map[string]int) -> (total: int, found: bool) {{
	count := len(values)
	size, known := sizes["cells"]
	for value in values {{
		total = max(total, value)
	}}
	if count > size && known {{
		return count, true
	}}
	_, _ = measure_%[0]d(values[1:], sizes)
	return 0, false
}}
`

@(private = "file")
Screen :: struct {
	conversation: Conversation,
	edited:       lsp.Position,
	visible:      lsp.Range,
}

@(private = "file")
open_screen :: proc(recorder: ^Recorder, screen: ^Screen) {
	recorder.is_failed ||= !begin_conversation(&screen.conversation, features.ALL, MORE_IMPORTS, MORE_CODE, TYPE_HINTS)
	look_at(screen, TYPED_AFTER)
}

@(private = "file")
look_at :: proc(screen: ^Screen, typed_after: string) {
	code := screen.conversation.project.code
	start := strings.index(code, typed_after)
	screen.edited = position_of(code, start + len(typed_after))
	screen.visible = {{screen.edited.line - SCREEN_LINES / 2, 0}, {screen.edited.line + SCREEN_LINES / 2, 0}}
}

@(private = "file")
edit :: proc(screen: ^Screen, version: int) {
	is_insertion := version % 2 == 1
	change := lsp.Content_Change {
		range = lsp.Range{screen.edited, {screen.edited.line, 0 if is_insertion else 1}},
		text  = "\t" if is_insertion else "",
	}
	params := lsp.Did_Change_Params{{screen.conversation.uri, version}, {change}}
	server.post(screen.conversation.running, lsp.encode_notification("textDocument/didChange", params, context.temp_allocator))
}

@(private = "file")
ask_for :: proc(screen: ^Screen, id: int, method: string, params: any) {
	server.post(screen.conversation.running, lsp.encode_request(i64(id), method, params, context.temp_allocator))
}

@(private = "file")
wait_for_wanted :: proc(recorder: ^Recorder, screen: ^Screen, found: int) {
	for screen.conversation.answers.count == found && !recorder.is_failed {
		recorder.is_failed ||= !wait_for_answer(&screen.conversation)
	}
}

tokens_of_a_screen :: proc(recorder: ^Recorder) {
	screen: Screen
	open_screen(recorder, &screen)
	defer end_conversation(&screen.conversation)
	screen.conversation.answers.wanted = `"data"`
	screen.conversation.answers.shortest = 1_000
	for version := 1; next_sample(recorder); version += 1 {
		found := screen.conversation.answers.count
		begin(recorder)
		edit(&screen, version)
		ask_for(&screen, version, "textDocument/semanticTokens/range", lsp.Semantic_Tokens_Range_Params{{screen.conversation.uri}, screen.visible})
		wait_for_wanted(recorder, &screen, found)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

tokens_of_a_file :: proc(recorder: ^Recorder) {
	screen: Screen
	open_screen(recorder, &screen)
	defer end_conversation(&screen.conversation)
	screen.conversation.answers.wanted = `"data"`
	screen.conversation.answers.shortest = 100_000
	for version := 1; next_sample(recorder); version += 1 {
		found := screen.conversation.answers.count
		begin(recorder)
		edit(&screen, version)
		ask_for(&screen, version, "textDocument/semanticTokens/full", lsp.Text_Document_Params{{screen.conversation.uri}})
		wait_for_wanted(recorder, &screen, found)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

hints_of_a_screen :: proc(recorder: ^Recorder) {
	screen: Screen
	open_screen(recorder, &screen)
	defer end_conversation(&screen.conversation)
	screen.conversation.answers.wanted = `"label"`
	screen.conversation.answers.shortest = 500
	for version := 1; next_sample(recorder); version += 1 {
		found := screen.conversation.answers.count
		begin(recorder)
		edit(&screen, version)
		ask_for(&screen, version, "textDocument/inlayHint", lsp.Inlay_Hint_Params{{screen.conversation.uri}, screen.visible})
		wait_for_wanted(recorder, &screen, found)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

hints_of_every_place :: proc(recorder: ^Recorder) {
	screen: Screen
	code := strings.builder_make()
	for i in 0 ..< HINTED_COPIES {
		fmt.sbprintf(&code, HINTED_CODE, i)
	}
	recorder.is_failed ||= !begin_conversation(&screen.conversation, features.ALL, MORE_IMPORTS, strings.to_string(code), EVERY_HINT)
	defer end_conversation(&screen.conversation)
	look_at(&screen, fmt.tprintf("measure_%d :: proc(values: []int, sizes: map[string]int) -> (total: int, found: bool) {{\n", HINTED_COPIES / 2))
	screen.conversation.answers.wanted = `"= 4800"`
	screen.conversation.answers.shortest = 3_000
	for version := 1; next_sample(recorder); version += 1 {
		found := screen.conversation.answers.count
		begin(recorder)
		edit(&screen, version)
		ask_for(&screen, version, "textDocument/inlayHint", lsp.Inlay_Hint_Params{{screen.conversation.uri}, screen.visible})
		wait_for_wanted(recorder, &screen, found)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

complete_while_colouring :: proc(recorder: ^Recorder) {
	screen: Screen
	open_screen(recorder, &screen)
	defer end_conversation(&screen.conversation)
	screen.conversation.answers.wanted = `"items"`
	for version := 1; next_sample(recorder); version += 1 {
		found := screen.conversation.answers.count
		edit(&screen, version)
		ask_for(&screen, 2 * version, "textDocument/semanticTokens/full", lsp.Text_Document_Params{{screen.conversation.uri}})
		time.sleep(2 * time.Millisecond)
		begin(recorder)
		ask_for(&screen, 2 * version + 1, "textDocument/completion", lsp.Text_Document_Position_Params{{screen.conversation.uri}, screen.edited})
		wait_for_wanted(recorder, &screen, found)
		end(recorder)
		free_all(context.temp_allocator)
	}
}
