package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "../src/workspace"
import "../tests/testkit"
import "base:runtime"
import "core:strings"
import "core:sync"
import "core:time"

ANNOTATION_LIMIT :: 10 * time.Millisecond

COMPLETE_ATTRIBUTES :: Benchmark{"edit to declaration attributes", Latency{ANNOTATION_LIMIT, 500, complete_attributes}}
COMPLETE_ASM_DIRECTIVES :: Benchmark{"edit to assembly directives", Latency{ANNOTATION_LIMIT, 500, complete_asm_directives}}
COMPLETE_FIELD_TAGS :: Benchmark{"edit to struct field tags", Latency{ANNOTATION_LIMIT, 500, complete_field_tags}}
HOVER_FIELD_TAGS :: Benchmark{"edit to hover of a struct field tag", Latency{ANNOTATION_LIMIT, 500, hover_field_tags}}

@(private = "file")
Annotation_Case :: struct {
	code:     string,
	wanted:   string,
	position: lsp.Position,
}

@(private = "file")
Annotation_Editor :: struct {
	server:   ^server.Server,
	directory: string,
	uri:      string,
	version:  int,
	last_id:  i64,
	answered: sync.Sema,
	answer:   string,
}

@(private = "file")
annotation_case :: proc(code, wanted: string) -> Annotation_Case {
	CURSOR :: "<|>"
	at := strings.index(code, CURSOR)
	cleaned := strings.concatenate({code[:at], code[at + len(CURSOR):]})
	return {cleaned, wanted, position_of(code, at)}
}

@(private = "file")
start_annotation_editor :: proc(editor: ^Annotation_Editor) {
	editor.directory = testkit.create_directory(nil)
	testkit.configure_odin_root(editor.directory, ODIN_ROOT)
	take_answer :: proc(data: rawptr, body: string) {
		beginning := body[:min(len(body), 64)]
		if !strings.contains(beginning, `"id"`) || strings.contains(beginning, `"method"`) {
			return
		}
		editor := (^Annotation_Editor)(data)
		delete(editor.answer, runtime.heap_allocator())
		editor.answer = strings.clone(body, runtime.heap_allocator())
		sync.post(&editor.answered)
	}
	editor.server = server.start({features.ALL, nil, 2, {editor, take_answer}, simulated_machine()})
	capabilities: lsp.Client_Capabilities
	capabilities.text_document.completion.completion_item = {
		snippets      = true,
		label_details = true,
	}
	ask_annotation(editor, "initialize", lsp.Initialize_Params{root_uri = workspace.uri_from_path(editor.directory), capabilities = capabilities})
	path := testkit.path_in(editor.directory, "main.odin")
	code := "package game\n"
	testkit.write_file(editor.directory, "main.odin", code)
	editor.uri = workspace.uri_from_path(path)
	server.post(editor.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{editor.uri, "odin", 0, code}}))
}

@(private = "file")
stop_annotation_editor :: proc(editor: ^Annotation_Editor) {
	delete(editor.answer, runtime.heap_allocator())
	server.finish(editor.server)
	testkit.remove_directory(editor.directory)
}

@(private = "file")
ask_annotation :: proc(editor: ^Annotation_Editor, method: string, params: any) {
	editor.last_id += 1
	server.post(editor.server, lsp.encode_request(editor.last_id, method, params, context.temp_allocator))
	sync.wait(&editor.answered)
}

@(private = "file")
time_annotations :: proc(recorder: ^Recorder, cases: []Annotation_Case, is_hover: bool) {
	editor := new(Annotation_Editor)
	start_annotation_editor(editor)
	defer stop_annotation_editor(editor)
	previous := "package game\n"
	for i := 0; next_sample(recorder); i += 1 {
		situation := cases[i % len(cases)]
		editor.version += 1
		change := lsp.Content_Change{{ {0, 0}, position_of(previous, len(previous))}, situation.code}
		previous = situation.code
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{editor.uri, editor.version}, {change}}, context.temp_allocator)
		request: string
		if is_hover {
			request = lsp.encode_request(editor.last_id + 1, "textDocument/hover", lsp.Text_Document_Position_Params{{editor.uri}, situation.position}, context.temp_allocator)
		} else {
			params := lsp.Completion_Params {
				text_document = {editor.uri},
				position      = situation.position,
			}
			params.ctx.trigger_kind = .Invoked
			request = lsp.encode_request(editor.last_id + 1, "textDocument/completion", params, context.temp_allocator)
		}
		editor.last_id += 1
		begin(recorder)
		server.post(editor.server, edit)
		server.post(editor.server, request)
		sync.wait(&editor.answered)
		end(recorder)
		recorder.is_failed ||= !strings.contains(editor.answer, situation.wanted)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
complete_attributes :: proc(recorder: ^Recorder) {
	cases := []Annotation_Case {
		annotation_case("package game\n\nBase :: struct {}\n\n@(<|>)\nT :: Base\n", `"label":"objc_class"`),
		annotation_case("package game\n\n@(<|>)\nspeed: int\n", `"label":"align"`),
		annotation_case("package game\n\nforeign {\n\t@(<|>)\n\tf :: proc() ---\n}\n", `"label":"cold"`),
		annotation_case("package game\n\n@(<|>)\nheal :: proc() -> int { return 1 }\n", `"label":"require_results"`),
		annotation_case("package game\n\nmain :: proc() {\n\t@(<|>)\n\tx := 1\n}\n", `"label":"static"`),
	}
	time_annotations(recorder, cases, false)
}

@(private = "file")
complete_asm_directives :: proc(recorder: ^Recorder) {
	cases := []Annotation_Case {
		annotation_case("package game\n\nsum :: asm(a: u64) [ #<|> ] { mov a, a }\n", `"label":"clobber"`),
		annotation_case("package game\n\nsum :: asm(a: u64) -> (b: u64) [ #volatile, #<|> ] { mov b, a }\n", `"label":"pure"`),
	}
	time_annotations(recorder, cases, false)
}

@(private = "file")
complete_field_tags :: proc(recorder: ^Recorder) {
	cases := []Annotation_Case {
		annotation_case("package game\n\nEntity :: struct {\n\tname: string `js<|>`\n}\n", `"label":"json"`),
		annotation_case("package game\n\nEntity :: struct {\n\tname: string `json:\"name\" fm<|>`\n}\n", `"label":"fmt"`),
		annotation_case("package game\n\nEntity :: struct {\n\tname: string `json:\"name,<|>\"`\n}\n", `"label":"omitempty"`),
	}
	time_annotations(recorder, cases, false)
}

@(private = "file")
hover_field_tags :: proc(recorder: ^Recorder) {
	cases := []Annotation_Case {
		annotation_case("package game\n\nEntity :: struct {\n\tname: string `js<|>on:\"name\"`\n}\n", "The key in JSON"),
		annotation_case("package game\n\nEntity :: struct {\n\tname: string `fmt:\"v<|>\"`\n}\n", "prints or reads this field"),
	}
	time_annotations(recorder, cases, true)
}
