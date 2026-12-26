package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "core:strings"
import "core:time"

QUICK_LIMIT :: 5 * time.Millisecond
ANSWER_LIMIT :: 10 * time.Millisecond

HOVER_ANYWHERE :: Benchmark{"hover at any place of 5,000 lines", Latency{QUICK_LIMIT, 2_000, hover_anywhere}}
HOVER_AFTER_EDIT :: Benchmark{"edit to hover", Latency{QUICK_LIMIT, 500, hover_after_edit}}
HOVER_IN_A_LARGE_CACHE :: Benchmark{"resolve under the cursor with base and core cached", Latency{2 * time.Millisecond, 1_000, resolve_in_a_large_cache}}
WAIT_WHILE_GIVING_BACK :: Benchmark{"longest wait while memory is given back", Latency{5 * time.Millisecond, 3, wait_while_memory_is_given_back}}
GIVE_BACK_MEMORY :: Benchmark{"give back the memory of base and core", Latency{200 * time.Millisecond, 2, give_back_memory}}
EDITS_MEMORY :: Benchmark{"memory after 1,000 edits with plenty of memory", Memory{90 << 20, edit_and_hover}}
HOVER_LARGE_STRUCT :: Benchmark{"edit to hover on a struct of 700 fields", Latency{QUICK_LIMIT, 500, hover_large_struct}}
SIGNATURES_AFTER_EDIT :: Benchmark{"edit to signature help", Latency{ANSWER_LIMIT, 500, signatures_after_edit}}
SIGNATURES_OF_A_LARGE_GROUP :: Benchmark{"edit to signature help on 44 overloads", Latency{ANSWER_LIMIT, 500, signatures_of_a_large_group}}
TYPE_DEFINITION_AFTER_EDIT :: Benchmark{"edit to type definition", Latency{QUICK_LIMIT, 500, type_definition_after_edit}}
HIGHLIGHT_AFTER_EDIT :: Benchmark{"edit to highlights of a variable", Latency{ANSWER_LIMIT, 500, highlight_after_edit}}
HIGHLIGHT_EVERYWHERE :: Benchmark{"edit to highlights of a field used 300 times", Latency{ANSWER_LIMIT, 500, highlight_everywhere}}
HIGHLIGHT_IN_A_LONG_PROCEDURE :: Benchmark{"edit to highlights of a variable used 3,000 times", Latency{ANSWER_LIMIT, 200, highlight_in_a_long_procedure}}
USING_ACTIONS_AFTER_EDIT :: Benchmark{"edit to the actions of a using", Latency{ANSWER_LIMIT, 500, using_actions_after_edit}}
CONTEXT_ACTIONS_AFTER_EDIT :: Benchmark{"edit to the actions of a call in a proc \"c\"", Latency{ANSWER_LIMIT, 500, context_actions_after_edit}}
FILLED_FIELDS_AFTER_EDIT :: Benchmark{"edit to filled struct fields", Latency{ANSWER_LIMIT, 500, filled_fields_after_edit}}
FILLED_PROCEDURES_AFTER_EDIT :: Benchmark{"edit to filled struct fields of procedures", Latency{ANSWER_LIMIT, 500, filled_procedures_after_edit}}
FILLED_CASES_AFTER_EDIT :: Benchmark{"edit to filled cases of a large enum", Latency{ANSWER_LIMIT, 500, filled_cases_after_edit}}
FILLED_VARIANTS_AFTER_EDIT :: Benchmark{"edit to filled cases of a large union", Latency{ANSWER_LIMIT, 500, filled_variants_after_edit}}

MORE_IMPORTS :: "import \"core:math/linalg/hlsl\"\nimport vk \"vendor:vulkan\"\n"

MORE_CODE :: `
ask_for_answers :: proc(camera: rl.Camera3D, table: vk.Device_VTable) {
	using camera
	rl.DrawCubeV(camera.position, target, rl.RED)
	bits := hlsl.asint(camera.position)
	other := table
}
answered :: proc() {}
called_from_c :: proc "c" () {
	rl.DrawFPS(0, 0)
	answered()
}
`

hover_anywhere :: proc(recorder: ^Recorder) {
	conversation: Conversation
	conversation.answers.wanted = `"jsonrpc"`
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, MORE_IMPORTS, MORE_CODE)
	defer end_conversation(&conversation)
	code := conversation.project.code
	positions := make([]lsp.Position, 1_000)
	offset := 0
	for &position in positions {
		offset = (offset + 7919) % len(code)
		position = position_of(code, offset)
		free_all(context.temp_allocator)
	}
	for i := 1; next_sample(recorder); i += 1 {
		begin(recorder)
		ask(&conversation, i, "textDocument/hover", positions[i % len(positions)])
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

hover_after_edit :: proc(recorder: ^Recorder) {
	edit_to_answer_at(recorder, "textDocument/hover", "DrawCubeV", "From package")
}

edit_and_hover :: proc() {
	simulated.pressure = .Plenty
	recorder := Recorder {
		samples = make([]time.Duration, 1_000),
	}
	hover_after_edit(&recorder)
	assert(!recorder.is_failed)
}

hover_large_struct :: proc(recorder: ^Recorder) {
	edit_to_answer_at(recorder, "textDocument/hover", "Device_VTable", "more lines")
}

signatures_after_edit :: proc(recorder: ^Recorder) {
	edit_to_answer_at(recorder, "textDocument/signatureHelp", "camera.position, target", "DrawCubeV(")
}

signatures_of_a_large_group :: proc(recorder: ^Recorder) {
	edit_to_answer_at(recorder, "textDocument/signatureHelp", "camera.position)", "asint_uint4(")
}

type_definition_after_edit :: proc(recorder: ^Recorder) {
	edit_to_answer_at(recorder, "textDocument/typeDefinition", "table", "vulkan")
}

highlight_after_edit :: proc(recorder: ^Recorder) {
	highlight_in_parser(recorder, "(p: ^Parser")
}

highlight_everywhere :: proc(recorder: ^Recorder) {
	highlight_in_parser(recorder, ".curr_tok")
}

highlight_in_a_long_procedure :: proc(recorder: ^Recorder) {
	LINE :: "\ttotal = total + 1\n"
	code := strings.concatenate({MORE_CODE, "count_for_long :: proc() -> int {\n\ttotal := 0\n", strings.repeat(LINE, 1_500), "\treturn total\n}\n"})
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, MORE_IMPORTS, code)
	defer end_conversation(&conversation)
	edit_and_ask(recorder, &conversation, "textDocument/documentHighlight", strings.index(conversation.project.code, "total := 0") + 1, `"kind"`)
}

@(private = "file")
highlight_in_parser :: proc(recorder: ^Recorder, place: string) {
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, MORE_IMPORTS, MORE_CODE)
	defer end_conversation(&conversation)
	edit_and_ask(recorder, &conversation, "textDocument/documentHighlight", strings.index(conversation.project.code, place) + 1, `"kind"`)
}

using_actions_after_edit :: proc(recorder: ^Recorder) {
	edit_to_answer_at(recorder, "textDocument/codeAction", "using camera", "explicit names")
}

context_actions_after_edit :: proc(recorder: ^Recorder) {
	edit_to_answer_at(recorder, "textDocument/codeAction", "answered()\n", "default_context")
}

filled_fields_after_edit :: proc(recorder: ^Recorder) {
	fill_and_resolve(recorder, "vk.PhysicalDeviceLimits{", "maxImageDimension1D = 0")
}

filled_procedures_after_edit :: proc(recorder: ^Recorder) {
	fill_and_resolve(recorder, "vk.Device_VTable{", "CmdDraw = nil")
}

filled_cases_after_edit :: proc(recorder: ^Recorder) {
	switch_and_resolve(recorder, MORE_IMPORTS, "format: vk.Format", "format", "case .BC1_RGB_UNORM_BLOCK:")
}

filled_variants_after_edit :: proc(recorder: ^Recorder) {
	switch_and_resolve(recorder, MORE_IMPORTS + "import \"base:runtime\"\n", "info: ^runtime.Type_Info", "v in info.variant", "case ^runtime.Type_Info_Named:")
}

@(private = "file")
Resolved_Action :: struct {
	title, wanted: string,
}

@(private = "file")
fill_and_resolve :: proc(recorder: ^Recorder, $LITERAL: string, wanted: string) {
	body := "fill_the_limits :: proc() {\n\tlimits := " + LITERAL + "}\n}\n"
	resolve_at(recorder, MORE_IMPORTS, body, LITERAL, {{"Fill missing struct fields", wanted}})
}

@(private = "file")
switch_and_resolve :: proc(recorder: ^Recorder, imports: string, $PARAMETER, $SUBJECT: string, wanted: string) {
	body := "complete_the_switch :: proc(" + PARAMETER + ") {\n\tswitch " + SUBJECT + " {\n\t}\n}\n"
	resolve_at(recorder, imports, body, "switch " + SUBJECT + " {", {{"Fill missing switch cases", wanted}, {"Add #partial to switch", "#partial "}})
}

@(private = "file")
resolve_at :: proc(recorder: ^Recorder, imports, body, place: string, expected: []Resolved_Action) {
	code := strings.concatenate({MORE_CODE, body})
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, imports, code)
	defer end_conversation(&conversation)
	conversation.answers.keeps = true
	code = conversation.project.code
	cursor := position_of(code, strings.last_index(code, place) + len(place))
	edited := position_of(code, strings.last_index(code, "\tother := table"))
	for version := 1; next_sample(recorder); version += 1 {
		context.allocator = context.temp_allocator
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{edited, {edited.line, 0 if is_insertion else 1}},
			text  = "\t" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{conversation.uri, version}, {change}}, context.temp_allocator)
		found := conversation.answers.count
		conversation.answers.wanted = expected[0].title
		begin(recorder)
		server.post(conversation.running, edit)
		ask(&conversation, version, "textDocument/codeAction", cursor)
		recorder.is_failed ||= !wait_for_answer(&conversation)
		offered: struct {
			result: []lsp.Code_Action,
		}
		recorder.is_failed ||= conversation.answers.count == found || !lsp.decode(conversation.answers.body, &offered)
		for each in expected {
			conversation.answers.wanted = each.wanted
			found = conversation.answers.count
			for action in offered.result {
				if action.title == each.title {
					server.post(conversation.running, lsp.encode_request(i64(version), "codeAction/resolve", action, context.temp_allocator))
					recorder.is_failed ||= !wait_for_answer(&conversation)
				}
			}
			recorder.is_failed ||= conversation.answers.count == found
		}
		end(recorder)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
edit_to_answer_at :: proc(recorder: ^Recorder, method, place, wanted: string) {
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, features.ALL, MORE_IMPORTS, MORE_CODE)
	defer end_conversation(&conversation)
	code := conversation.project.code
	start := strings.last_index(code, "ask_for_answers")
	edit_and_ask(recorder, &conversation, method, start + strings.index(code[start:], place) + 1, wanted)
}

edit_and_ask :: proc(recorder: ^Recorder, conversation: ^Conversation, method: string, offset: int, wanted: string) {
	conversation.answers.wanted = wanted
	code := conversation.project.code
	cursor := position_of(code, offset)
	edited := position_of(code, strings.last_index(code, "\tother := table"))
	for version := 1; next_sample(recorder); version += 1 {
		found := conversation.answers.count
		begin(recorder)
		type_tab(conversation, edited, version)
		ask(conversation, version, method, cursor)
		recorder.is_failed ||= !wait_for_answer(conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		free_all(context.temp_allocator)
	}
}

type_tab :: proc(conversation: ^Conversation, place: lsp.Position, version: int) {
	is_insertion := version % 2 == 1
	change := lsp.Content_Change {
		range = lsp.Range{place, {place.line, 0 if is_insertion else 1}},
		text  = "\t" if is_insertion else "",
	}
	params := lsp.Did_Change_Params{{conversation.uri, version}, {change}}
	server.post(conversation.running, lsp.encode_notification("textDocument/didChange", params, context.temp_allocator))
}

ask :: proc(conversation: ^Conversation, id: int, method: string, position: lsp.Position) {
	request: string
	if method == "textDocument/codeAction" {
		params := lsp.Code_Action_Params {
			text_document = {conversation.uri},
			range         = {position, position},
		}
		request = lsp.encode_request(i64(id), method, params, context.temp_allocator)
	} else {
		request = lsp.encode_request(i64(id), method, lsp.Text_Document_Position_Params{{conversation.uri}, position}, context.temp_allocator)
	}
	server.post(conversation.running, request)
}
