package bench

import "../src/lsp"
import "../src/text"
import "../src/workspace"
import "../tests/testkit"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

USAGES_OF_A_LOCAL :: Benchmark{"usages of a local after an edit", Latency{10 * time.Millisecond, 300, find_usages_of_a_local}}
USAGES_IN_CORE :: Benchmark{"usages of a widely used name in a copy of core", Latency{1 * time.Second, 5, find_usages_in_core}}
FIRST_USAGES_IN_CORE :: Benchmark{"first usages of that name in a copy of core", Latency{100 * time.Millisecond, 5, find_first_usages_in_core}}
USAGES_OF_A_COMMON_WORD :: Benchmark{"usages of a declaration whose name is everywhere in core", Latency{200 * time.Millisecond, 5, find_usages_of_a_common_word}}
RENAME_IN_CORE :: Benchmark{"rename a type used across a copy of core", Latency{1 * time.Second, 5, rename_in_core}}
USAGES_MEMORY :: Benchmark{"memory after usages and renames in core", Memory{LOW_MEMORY, search_and_rename_in_core}}

RENAME_WITH_PROFILES :: Benchmark{"rename a field that the last of four profiles reaches, 300 files", Latency{500 * time.Millisecond, 5, rename_across_profiles}}
RENAMES_MEMORY :: Benchmark{"memory of eight renames over 300 files", Memory{LOW_MEMORY, rename_in_many_files}}

@(private = "file")
MIN_USAGES_IN_CORE :: 2_000

@(private = "file")
MIN_RENAMED_FILES :: 20

@(private = "file")
MIN_USAGES_OF_A_COMMON_WORD :: 100

@(private = "file")
tester: testing.T

@(private = "file")
Spot :: struct {
	path, code: string,
	offset:     int,
}

@(private = "file")
spot_in :: proc(client: ^testkit.Client, path, before: string) -> Spot {
	code := testkit.code_at(client, path)
	offset := strings.index(code, before)
	fmt.assertf(offset >= 0, "%s contains no %q", path, before)
	return {path, code, offset + len(before)}
}

@(private = "file")
position_of :: proc(client: ^testkit.Client, spot: Spot) -> lsp.Position {
	return text.range_at(spot.code, text.line_starts(spot.code, context.temp_allocator), spot.offset, spot.offset, client.encoding).start
}

@(private = "file")
type_below :: proc(client: ^testkit.Client, spot: Spot, round: int) {
	edited := strings.concatenate({spot.code, fmt.tprintf("\ntyped_%d :: 1\n", round)}, context.temp_allocator)
	testkit.change_document(client, spot.path, edited)
}

@(private = "file")
open_at :: proc(client: ^testkit.Client, path, before: string) -> Spot {
	spot := spot_in(client, path, before)
	if path not_in client.documents {
		testkit.open_document(client, path, spot.code)
	}
	return spot
}

@(private = "file")
reference_params :: proc(client: ^testkit.Client, spot: Spot) -> lsp.Reference_Params {
	params := lsp.Reference_Params {
		text_document = {testkit.uri_in(client, spot.path)},
		position      = position_of(client, spot),
	}
	params.ctx.include_declaration = true
	return params
}

@(private = "file")
start_editor :: proc(directory: string) -> ^testkit.Client {
	options := testkit.default_options()
	options.reader = simulated_machine()
	return testkit.start_server_in(&tester, directory, options)
}

@(private = "file")
copy_core :: proc() -> string {
	directory := testkit.create_directory(nil)
	copy_directory(testkit.path_in(ODIN_ROOT, "core"), testkit.path_in(directory, "core"))
	testkit.write_file(directory, workspace.CONFIG_NAME, fmt.aprintf(`{{"odin_root": %q, "collections": {{"core": %q}}}}`, ODIN_ROOT, testkit.path_in(directory, "core")))
	return directory
}

@(private = "file")
copy_directory :: proc(source, destination: string) {
	os.make_directory_all(destination)
	entries, _ := os.read_all_directory_by_path(source, context.allocator)
	for entry in entries {
		copied := testkit.path_in(destination, entry.name)
		if entry.type == .Directory {
			copy_directory(entry.fullpath, copied)
		} else if strings.has_suffix(entry.name, ".odin") {
			content, _ := os.read_entire_file(entry.fullpath, context.allocator)
			_ = os.write_entire_file(copied, content)
			delete(content)
		}
	}
}

find_usages_of_a_local :: proc(recorder: ^Recorder) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	code := real_code()
	testkit.write_file(directory, "parser.odin", code)
	client := start_editor(directory)
	defer testkit.disconnect(client)
	testkit.open_document(client, "parser.odin", code)
	for i := 0; next_sample(recorder); i += 1 {
		edited := strings.concatenate({code, fmt.tprintf("\ntyped_%d :: 1\n", i)}, context.temp_allocator)
		testkit.change_document(client, "parser.odin", edited)
		params := reference_params(client, spot_in(client, "parser.odin", "parse_file :: proc("))
		begin(recorder)
		locations, _ := testkit.request_result(client, "textDocument/references", params, []lsp.Location)
		end(recorder)
		recorder.is_failed ||= len(locations) < 10
		free_all(context.temp_allocator)
	}
}

@(private = "file")
WIDELY_USED_PATH :: "core/strings/builder.odin"

@(private = "file")
WIDELY_USED_BEFORE :: "\nwrite_str"

find_usages_in_core :: proc(recorder: ^Recorder) {
	client := editor_of_core()
	spot := open_at(client, WIDELY_USED_PATH, WIDELY_USED_BEFORE)
	params := reference_params(client, spot)
	for i := 0; next_sample(recorder); i += 1 {
		type_below(client, spot, i)
		begin(recorder)
		locations, _ := testkit.request_result(client, "textDocument/references", params, []lsp.Location)
		end(recorder)
		recorder.is_failed ||= len(locations) < MIN_USAGES_IN_CORE
	}
}

find_first_usages_in_core :: proc(recorder: ^Recorder) {
	client := editor_of_core()
	spot := open_at(client, WIDELY_USED_PATH, WIDELY_USED_BEFORE)
	params := reference_params(client, spot)
	for i := 0; next_sample(recorder); i += 1 {
		type_below(client, spot, i)
		params.partial_result_token = lsp.Request_Id(i64(i))
		begin(recorder)
		id := testkit.send_request(client, "textDocument/references", params)
		_, has_first := testkit.wait_for_call(client, .Notification, lsp.PROGRESS)
		end(recorder)
		_, has_answer := testkit.wait_for_answer(client, id)
		for {
			_ = testkit.wait_for_call(client, .Notification, lsp.PROGRESS, time.Millisecond) or_break
		}
		recorder.is_failed ||= !has_first || !has_answer
	}
}

find_usages_of_a_common_word :: proc(recorder: ^Recorder) {
	client := editor_of_core()
	spot := open_at(client, "core/c/libc/types.odin", "\nin")
	params := reference_params(client, spot)
	for i := 0; next_sample(recorder); i += 1 {
		type_below(client, spot, i)
		begin(recorder)
		locations, _ := testkit.request_result(client, "textDocument/references", params, []lsp.Location)
		end(recorder)
		recorder.is_failed ||= len(locations) < MIN_USAGES_OF_A_COMMON_WORD
	}
}

@(private = "file")
core_directory: string

@(private = "file")
core_editor: ^testkit.Client

@(private = "file")
CORE := Setup {
	build = proc() {
		core_directory = copy_core()
		core_editor = start_editor(core_directory)
	},
	tear_down = proc() {
		testkit.disconnect(core_editor)
		testkit.remove_directory(core_directory)
	},
}

@(private = "file")
editor_of_core :: proc() -> ^testkit.Client {
	use_setup(&CORE)
	return core_editor
}

@(private = "file")
rename_builder :: proc(client: ^testkit.Client) -> bool {
	spot := spot_in(client, "core/strings/builder.odin", "\nBuilder :: struct")
	spot.offset -= len("Builder :: struct")
	params := lsp.Rename_Params{{testkit.uri_in(client, spot.path)}, position_of(client, spot), "Text_Builder"}
	edit, _ := testkit.request_result(client, "textDocument/rename", params, lsp.Workspace_Edit)
	return len(edit.changes) >= MIN_RENAMED_FILES
}

rename_in_core :: proc(recorder: ^Recorder) {
	client := editor_of_core()
	spot := open_at(client, WIDELY_USED_PATH, WIDELY_USED_BEFORE)
	for i := 0; next_sample(recorder); i += 1 {
		type_below(client, spot, i)
		begin(recorder)
		is_renamed := rename_builder(client)
		end(recorder)
		recorder.is_failed ||= !is_renamed
	}
}

search_and_rename_in_core :: proc() {
	client := start_editor(copy_core())
	params := reference_params(client, spot_in(client, WIDELY_USED_PATH, WIDELY_USED_BEFORE))
	for _ in 0 ..< 5 {
		locations, _ := testkit.request_result(client, "textDocument/references", params, []lsp.Location)
		assert(len(locations) >= MIN_USAGES_IN_CORE)
		assert(rename_builder(client))
	}
}

@(private = "file")
MANY_FILES :: 300

@(private = "file")
PROCEDURES_PER_FILE :: 100

rename_across_profiles :: proc(recorder: ^Recorder) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	config := `{{"odin_root": %q, "profiles": {{"a": {{"defines": {{"A": true}}}}, "b": {{"defines": {{"B": true}}}}, "c": {{"defines": {{"C": true}}}}, "d": {{"defines": {{"D": true}}}}}}, "default_profile": "a"}}`
	testkit.write_file(directory, workspace.CONFIG_NAME, fmt.aprintf(config, ODIN_ROOT))
	testkit.write_file(directory, "shared/shared.odin", "package shared\n\nCounter :: struct {\n\tcount: int,\n}\n")
	for i in 0 ..< MANY_FILES {
		code := fmt.aprintf("package part_%d\n\nimport \"../shared\"\n\nwhen #config(D, false) {{\n\tcurrent :: proc() -> shared.Counter {{\n\t\treturn {{}}\n\t}}\n}}\n\nstep :: proc() -> int {{\n\twhen #config(D, false) {{\n\t\tcounter := current()\n\t\treturn counter.count\n\t}}\n\treturn 0\n}}\n", i)
		testkit.write_file(directory, fmt.tprintf("part_%d/part.odin", i), code)
	}
	client := start_editor(directory)
	defer testkit.disconnect(client)
	spot := open_at(client, "shared/shared.odin", "\n\t")
	params := lsp.Rename_Params{{testkit.uri_in(client, spot.path)}, position_of(client, spot), "total"}
	for i := 0; next_sample(recorder); i += 1 {
		type_below(client, spot, i)
		begin(recorder)
		edit, _ := testkit.request_result(client, "textDocument/rename", params, lsp.Workspace_Edit)
		end(recorder)
		recorder.is_failed ||= len(edit.changes) != MANY_FILES + 1
	}
}

rename_in_many_files :: proc() {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	testkit.write_file(directory, "shared/shared.odin", "package shared\n\ncount := 1\n")
	for i in 0 ..< MANY_FILES {
		code := strings.builder_make()
		fmt.sbprintf(&code, "package part_%d\n\nimport \"../shared\"\n", i)
		for j in 0 ..< PROCEDURES_PER_FILE {
			fmt.sbprintf(
				&code,
				"\nstep_%d :: proc(a: int, b: string) -> int {{\n\tx := a * 2\n\tfor c in b {{\n\t\tx += int(c)\n\t}}\n\treturn x + shared.count\n}}\n",
				j,
			)
		}
		testkit.write_file(directory, fmt.tprintf("part_%d/part.odin", i), strings.to_string(code))
		delete(code.buf)
	}
	client := start_editor(directory)
	defer testkit.disconnect(client)
	spot := spot_in(client, "shared/shared.odin", "package shared\n\n")
	requests: [8]i64
	for &id, i in requests {
		id = testkit.send_request(client, "textDocument/rename", lsp.Rename_Params{{testkit.uri_in(client, spot.path)}, position_of(client, spot), fmt.aprintf("total_%d", i)})
	}
	for id in requests {
		answer, is_answered := testkit.wait_for_answer(client, id)
		assert(is_answered && answer.error == "" && strings.count(answer.result, "part.odin") == MANY_FILES)
	}
}
