package bench

import "../src/lsp"
import "../src/text"
import "../tests/testkit"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"

PARAMETER_ACTIONS :: Benchmark{"parameter actions in a file of 5,000 lines", Latency{10 * time.Millisecond, 300, offer_parameter_actions}}
FIRST_PARAMETER_ACTIONS :: Benchmark{"first parameter actions in a file opened a moment ago", Latency{2 * time.Millisecond, 5, offer_first_actions}}
PARAMETER_ACTIONS_NEAR_CALLS :: Benchmark{"parameter actions with 500 calls in the file", Latency{10 * time.Millisecond, 100, offer_actions_near_calls}}
PARAMETER_ACTIONS_NEAR_LONG_CALLS :: Benchmark{"parameter actions with 500 calls over several lines", Latency{10 * time.Millisecond, 100, offer_actions_near_long_calls}}
PARAMETER_ACTIONS_NEAR_OTHER_CALLS :: Benchmark{"parameter actions below 500 calls of another procedure", Latency{10 * time.Millisecond, 100, offer_actions_near_other_calls}}
PARAMETER_CHANGE :: Benchmark{"change a parameter across 6,000 calls", Latency{1 * time.Second, 5, change_a_parameter}}
PARAMETER_MEMORY :: Benchmark{"memory of parameter changes over 300 files", Memory{LOW_MEMORY, change_parameters_in_many_files}}

@(private = "file")
CALLING_FILES :: 300

@(private = "file")
TIME_TO_SETTLE :: 100 * time.Millisecond

@(private = "file")
CALLS_PER_FILE :: 20

@(private = "file")
tester: testing.T

@(private = "file")
shipped_options :: proc() -> testkit.Options {
	options := testkit.default_options()
	options.reader = simulated_machine()
	return options
}

@(private = "file")
range_of_marked :: proc(client: ^testkit.Client, code, before, marked: string) -> lsp.Range {
	start := strings.index(code, before)
	fmt.assertf(start >= 0, "the code does not contain %q", before)
	start += len(before)
	return text.range_at(code, text.line_starts(code, context.temp_allocator), start, start + len(marked), client.encoding)
}

@(private = "file")
actions_at :: proc(client: ^testkit.Client, path: string, range: lsp.Range) -> []lsp.Code_Action {
	params := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, path)}, range = range}
	params.ctx.only = {lsp.REFACTOR}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	return actions
}

@(private = "file")
calls_directory: string

@(private = "file")
calls_editor: ^testkit.Client

@(private = "file")
CALLS := Setup {
	build = proc() {
		calls_directory = testkit.create_directory(nil)
		testkit.configure_odin_root(calls_directory, ODIN_ROOT)
		calls_editor = testkit.start_server_in(&tester, calls_directory, shipped_options())
	},
	tear_down = proc() {
		testkit.disconnect(calls_editor)
		testkit.remove_directory(calls_directory)
	},
}

@(private = "file")
open_fixture :: proc(path, code: string) -> ^testkit.Client {
	use_setup(&CALLS)
	testkit.write_file(calls_directory, path, code)
	testkit.open_document(calls_editor, path, code)
	return calls_editor
}

offer_parameter_actions :: proc(recorder: ^Recorder) {
	code := real_code()
	client := open_fixture("parser/parser.odin", code)
	for i := 0; next_sample(recorder); i += 1 {
		edited := strings.concatenate({code, fmt.tprintf("\ntyped_%d :: 1\n", i)}, context.temp_allocator)
		testkit.change_document(client, "parser/parser.odin", edited)
		is_extraction := i % 2 == 0
		range: lsp.Range
		if is_extraction {
			range = range_of_marked(client, edited, "p.tok.flags += ", "{.Insert_Semicolon}")
		} else {
			range = range_of_marked(client, edited, "parse_file :: proc(p: ^Parser, ", "")
		}
		begin(recorder)
		actions := actions_at(client, "parser/parser.odin", range)
		end(recorder)
		found := false
		for action in actions {
			found ||= action.title == ("Extract parameter" if is_extraction else "Delete parameter")
		}
		recorder.is_failed ||= !found
		free_all(context.temp_allocator)
	}
}

offer_first_actions :: proc(recorder: ^Recorder) {
	code := real_code()
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	testkit.write_file(directory, "parser/parser.odin", code)
	for next_sample(recorder) {
		client := testkit.start_server_in(&tester, directory, shipped_options())
		testkit.open_document(client, "parser/parser.odin", code)
		stay_busy(TIME_TO_SETTLE)
		range := range_of_marked(client, code, "parse_file :: proc(p: ^Parser, ", "")
		begin(recorder)
		actions := actions_at(client, "parser/parser.odin", range)
		end(recorder)
		found := false
		for action in actions {
			found ||= action.title == "Delete parameter"
		}
		recorder.is_failed ||= !found
		testkit.disconnect(client)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
stay_busy :: proc(duration: time.Duration) {
	started := time.tick_now()
	for time.tick_since(started) < duration {
	}
}

offer_actions_near_calls :: proc(recorder: ^Recorder) {
	offer_actions_below(recorder, "near/game.odin", "scale(a, %d)")
}

offer_actions_near_long_calls :: proc(recorder: ^Recorder) {
	offer_actions_below(recorder, "long/game.odin", "scale(\n\t\ta,\n\t\t%d,\n\t)")
}

offer_actions_near_other_calls :: proc(recorder: ^Recorder) {
	offer_actions_below(recorder, "other/game.odin", "other(\n\t\ta,\n\t\t%d,\n\t)")
}

@(private = "file")
offer_actions_below :: proc(recorder: ^Recorder, path, call: string) {
	builder := strings.builder_make()
	defer strings.builder_destroy(&builder)
	strings.write_string(&builder, "package game\n")
	for i in 0 ..< 500 {
		fmt.sbprintf(&builder, "\ncaller_%d :: proc(a: int) -> int {{\n\treturn ", i)
		fmt.sbprintf(&builder, call, i)
		strings.write_string(&builder, "\n}\n")
	}
	strings.write_string(&builder, "\nother :: proc(a, b: int) -> int {\n\treturn a + b\n}\n")
	strings.write_string(&builder, "\nscale :: proc(value, factor: int) -> int {\n\treturn value * factor + 10\n}\n")
	code := strings.to_string(builder)
	client := open_fixture(path, code)
	for i := 0; next_sample(recorder); i += 1 {
		edited := strings.concatenate({code, fmt.tprintf("\ntyped_%d :: 1\n", i)}, context.temp_allocator)
		testkit.change_document(client, path, edited)
		range := range_of_marked(client, edited, "value * factor + ", "10")
		begin(recorder)
		actions := actions_at(client, path, range)
		end(recorder)
		found := false
		for action in actions {
			found ||= action.title == "Extract parameter"
		}
		recorder.is_failed ||= !found
		free_all(context.temp_allocator)
	}
}

@(private = "file")
write_many_calls :: proc() -> (directory: string, declaration: string) {
	directory = testkit.create_directory(nil)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	declaration = "package shared\n\ntotal :: proc(value: int, spare: int) -> int {\n\treturn value * 10\n}\n"
	testkit.write_file(directory, "shared/shared.odin", declaration)
	for i in 0 ..< CALLING_FILES {
		code := strings.builder_make()
		fmt.sbprintf(&code, "package part_%d\n\nimport \"../shared\"\n", i)
		for j in 0 ..< CALLS_PER_FILE {
			fmt.sbprintf(&code, "\nstep_%d :: proc(a: int) -> int {{\n\tx := a * 2\n\tfor c in 0 ..< a {{\n\t\tx += shared.total(c, x)\n\t}}\n\treturn x\n}}\n", j)
		}
		testkit.write_file(directory, fmt.tprintf("part_%d/part.odin", i), strings.to_string(code))
		delete(code.buf)
	}
	return
}

@(private = "file")
change :: proc(client: ^testkit.Client, declaration, before, marked, title: string) -> bool {
	range := range_of_marked(client, declaration, before, marked)
	for action in actions_at(client, "shared/shared.odin", range) {
		if action.title != title {
			continue
		}
		resolved, answered := testkit.request_result(client, "codeAction/resolve", action, lsp.Code_Action)
		edit, has_edit := resolved.edit.?
		return answered && has_edit && len(edit.changes) > CALLING_FILES
	}
	return false
}

@(private = "file")
start_indexed_editor :: proc(directory: string) -> ^testkit.Client {
	client := testkit.start_server_in(&tester, directory, shipped_options())
	testkit.open_document(client, "shared/shared.odin", testkit.read_file(directory, "shared/shared.odin"))
	params := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, "shared/shared.odin")}}
	declaration := testkit.code_at(client, "shared/shared.odin")
	params.range = range_of_marked(client, declaration, "total :: proc(value: int, ", "spare")
	params.ctx.only = {lsp.REFACTOR}
	for {
		for action in actions_at(client, "shared/shared.odin", params.range) {
			if action.title != "Delete parameter" {
				continue
			}
			answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", action))
			if answer.error == "" {
				return client
			}
			fmt.assertf(strings.contains(answer.error, "being indexed"), "unexpected failure: %s", answer.error)
		}
		time.sleep(5 * time.Millisecond)
	}
}

change_a_parameter :: proc(recorder: ^Recorder) {
	directory, declaration := write_many_calls()
	defer testkit.remove_directory(directory)
	client := start_indexed_editor(directory)
	defer testkit.disconnect(client)
	for i := 0; next_sample(recorder); i += 1 {
		testkit.change_document(client, "shared/shared.odin", strings.concatenate({declaration, fmt.tprintf("\ntyped_%d :: 1\n", i)}, context.temp_allocator))
		begin(recorder)
		is_changed: bool
		if i % 2 == 0 {
			is_changed = change(client, declaration, "total :: proc(value: int, ", "spare", "Delete parameter")
		} else {
			is_changed = change(client, declaration, "return value * ", "10", "Extract parameter")
		}
		end(recorder)
		recorder.is_failed ||= !is_changed
	}
}

change_parameters_in_many_files :: proc() {
	directory, declaration := write_many_calls()
	defer testkit.remove_directory(directory)
	client := start_indexed_editor(directory)
	defer testkit.disconnect(client)
	assert(change(client, declaration, "total :: proc(value: int, ", "spare", "Delete parameter"))
	assert(change(client, declaration, "return value * ", "10", "Extract parameter"))
}
