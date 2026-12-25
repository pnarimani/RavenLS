package bench

import "../src/features/formatting"
import "../src/lsp"
import "../src/request"
import "../src/server"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

FORMAT_TIDY_FILE :: Benchmark{"format 5,000 tidy lines after an edit", Latency{10 * time.Millisecond, 500, format_tidy_file}}
FORMAT_UNTIDY_FILE :: Benchmark{"format 5,000 untidy lines after an edit", Latency{10 * time.Millisecond, 500, format_untidy_file}}
FORMAT_BLANK_LINES :: Benchmark{"format 5,000 lines that need blank lines after an edit", Latency{10 * time.Millisecond, 500, format_file_without_blank_lines}}
FORMAT_LINE_BREAK :: Benchmark{"format after typing a line break", Latency{5 * time.Millisecond, 1_000, format_after_line_break}}
FORMAT_BRACE :: Benchmark{"format after typing a closing brace", Latency{5 * time.Millisecond, 1_000, format_after_brace}}
FORMAT_WIDE_TABLE :: Benchmark{"format a table of 300 rows with 600 columns", Latency{600 * time.Millisecond, 20, format_wide_table}}
FORMAT_MEMORY :: Benchmark{"memory of a server that formats", Memory{LOW_MEMORY, format_long_files}}

@(private = "file")
URI :: "file:///bench.odin"

@(private = "file")
FEATURES := []request.Feature{formatting.FEATURE}

@(private = "file")
Editor :: struct {
	running:  ^server.Server,
	answered: sync.Sema,
	length:   int,
	version:  int,
}

@(private = "file")
open_editor :: proc(editor: ^Editor, code: string, folder := "") -> bool {
	note_answer :: proc(data: rawptr, body: string) {
		editor := (^Editor)(data)
		editor.length = len(body)
		sync.post(&editor.answered)
	}
	editor.running = server.start({FEATURES, nil, 8, {editor, note_answer}, simulated_machine()})
	params: lsp.Initialize_Params
	if folder != "" {
		params.workspace_folders = []lsp.Workspace_Folder{{workspace.uri_from_path(folder, context.temp_allocator), "bench"}}
	}
	server.post(editor.running, lsp.encode_request(i64(0), "initialize", params))
	is_ready := sync.wait_with_timeout(&editor.answered, 5 * time.Second)
	server.post(editor.running, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{URI, "odin", 0, code}}))
	return is_ready
}

@(private = "file")
type_and_ask :: proc(editor: ^Editor, recorder: ^Recorder, change: lsp.Content_Change, method: string, params: $T) {
	editor.version += 1
	edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{URI, editor.version}, {change}}, context.temp_allocator)
	question := lsp.encode_request(i64(editor.version), method, params, context.temp_allocator)
	begin(recorder)
	server.post(editor.running, edit)
	server.post(editor.running, question)
	recorder.is_failed ||= !sync.wait_with_timeout(&editor.answered, 5 * time.Second)
	end(recorder)
}

@(private = "file")
format_file :: proc(recorder: ^Recorder, code, after: string, least_answer, most_answer: int, folder := "") {
	editor: Editor
	recorder.is_failed ||= !open_editor(&editor, code, folder)
	defer server.finish(editor.running)
	cursor := position_after(code, after)
	for next_sample(recorder) {
		is_insertion := editor.version % 2 == 0
		change := lsp.Content_Change {
			range = lsp.Range{cursor, {cursor.line, cursor.character if is_insertion else cursor.character + 1}},
			text  = "\t" if is_insertion else "",
		}
		type_and_ask(&editor, recorder, change, "textDocument/formatting", lsp.Document_Formatting_Params{text_document = {URI}})
		recorder.is_failed ||= editor.length < least_answer || editor.length > most_answer
		free_all(context.temp_allocator)
	}
}

format_tidy_file :: proc(recorder: ^Recorder) {
	format_file(recorder, real_code(), TYPED_AFTER, 0, 200_000)
}

format_untidy_file :: proc(recorder: ^Recorder) {
	format_file(recorder, untidy_code(), TYPED_AFTER, 300_000, max(int))
}

format_file_without_blank_lines :: proc(recorder: ^Recorder) {
	folder, error := os.make_directory_temp("", "ravenls-bench-*", context.allocator)
	fmt.assertf(error == nil, "could not create a directory: %v", error)
	defer delete(folder)
	defer os.remove_all(folder)
	config, _ := os.join_path({folder, workspace.CONFIG_NAME}, context.temp_allocator)
	_ = os.write_entire_file(config, `{"format": {"blank_lines_after_control_flow": 1}}`)
	format_file(recorder, real_code(), TYPED_AFTER, 10_000, max(int), folder)
}

format_wide_table :: proc(recorder: ^Recorder) {
	format_file(recorder, wide_table(), "[][]int{\n", 10_000, max(int))
}

format_long_files :: proc() {
	recorder := Recorder {
		samples = make([]time.Duration, 100),
	}
	format_tidy_file(&recorder)
	recorder = {samples = recorder.samples}
	format_untidy_file(&recorder)
	assert(!recorder.is_failed)
}

format_after_line_break :: proc(recorder: ^Recorder) {
	format_after_typing(recorder, real_code(), TYPED_AFTER, "\n")
}

format_after_brace :: proc(recorder: ^Recorder) {
	code := real_code()
	start := strings.index(code, TYPED_AFTER)
	brace := start + strings.index(code[start:], "\n}\n") + 1
	without_brace := strings.concatenate({code[:brace], code[brace + 1:]})
	format_after_typing(recorder, without_brace, code[start:brace], "}")
}

@(private = "file")
format_after_typing :: proc(recorder: ^Recorder, code, after, typed: string) {
	editor: Editor
	recorder.is_failed ||= !open_editor(&editor, code)
	defer server.finish(editor.running)
	start := position_after(code, after)
	end := lsp.Position{start.line + 1, 0} if typed == "\n" else lsp.Position{start.line, start.character + 1}
	for next_sample(recorder) {
		is_insertion := editor.version % 2 == 0
		change := lsp.Content_Change {
			range = lsp.Range{start, start if is_insertion else end},
			text  = typed if is_insertion else "",
		}
		params := lsp.Document_On_Type_Formatting_Params {
			text_document = {URI},
			position      = end if is_insertion else start,
			character     = typed if is_insertion else "\n",
		}
		type_and_ask(&editor, recorder, change, "textDocument/onTypeFormatting", params)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
position_after :: proc(code, text: string) -> lsp.Position {
	index := strings.index(code, text)
	fmt.assertf(index >= 0, "the benchmark file does not contain %q", text)
	return {u32(strings.count(code[:index + len(text)], "\n")), 0}
}

@(private = "file")
untidy_code :: proc() -> string {
	result := strings.builder_make()
	code := real_code()
	for line in strings.split_lines_iterator(&code) {
		text := strings.trim_left(line, "\t")
		for _ in 0 ..< len(line) - len(text) {
			strings.write_string(&result, "    ")
		}
		if strings.has_suffix(text, ")") && strings.has_prefix(text, "append") {
			strings.write_string(&result, text)
			strings.write_string(&result, " ;  \n")
		} else {
			strings.write_string(&result, text)
			strings.write_string(&result, "\n")
		}
	}
	return strings.to_string(result)
}

@(private = "file")
wide_table :: proc() -> string {
	result := strings.builder_make()
	digits := [?]u32{10, 100, 1_000, 10_000, 100_000}
	strings.write_string(&result, "package table\n\nTABLE := [][]int{\n")
	for row in 0 ..< 300 {
		strings.write_string(&result, "\t{")
		for column in 0 ..< 600 {
			mixed := u32(row * 600 + column) * 2654435761
			if mixed % 3 == 0 {
				strings.write_string(&result, "  ")
			}
			fmt.sbprint(&result, mixed % digits[(mixed >> 16) % 5])
			strings.write_string(&result, ", ")
		}
		strings.write_string(&result, "},\n")
	}
	strings.write_string(&result, "}\n")
	return strings.to_string(result)
}
