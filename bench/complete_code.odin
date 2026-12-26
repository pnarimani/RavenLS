package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "../src/services"
import "../src/workspace"
import "../tests/testkit"
import "base:runtime"
import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

COMPLETE_MEMBERS :: Benchmark{"complete members", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_code(recorder, MEMBERS)}}}
COMPLETE_NAMES :: Benchmark{"complete names in scope", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_code(recorder, NAMES)}}}
COMPLETE_ONE_LETTER :: Benchmark{"complete one letter with auto import", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_code(recorder, ONE_LETTER)}}}
COMPLETE_THREE_LETTERS :: Benchmark{"complete three letters with auto import", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_code(recorder, THREE_LETTERS)}}}
EDIT_TO_MEMBERS :: Benchmark{"edit to members", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, MEMBERS)}}}
EDIT_TO_NAMES :: Benchmark{"edit to names in scope", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, NAMES)}}}
EDIT_TO_ONE_LETTER :: Benchmark{"edit to one letter with auto import", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, ONE_LETTER)}}}
EDIT_TO_THREE_LETTERS :: Benchmark{"edit to three letters with auto import", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, THREE_LETTERS)}}}
EDIT_TO_METHODS :: Benchmark{"edit to fake methods", Latency{METHODS_LIMIT, 1_000, proc(recorder: ^Recorder) {complete_after_edit(recorder, METHODS)}}}
EDIT_TO_UNROLLED_LOOPS :: Benchmark{"edit to what an unrolled loop can loop over", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, UNROLLED_LOOPS)}}}
EDIT_AMONG_MANY_PACKAGES :: Benchmark{"edit to auto import among 1,000 packages that import each other", Latency{HUGE_WORKSPACE_LIMIT, 500, complete_among_many_packages}}
COMPLETION_MEMORY :: Benchmark{"memory of a server that completes", Memory{LOW_MEMORY, complete_everything}}
EDIT_TO_MIXED_METHODS :: Benchmark{"edit to fake methods with 0 to 3 letters on changing receivers", Latency{METHODS_LIMIT, 1_000, proc(recorder: ^Recorder) {complete_after_edit(recorder, mixed_methods())}}}
FIRST_METHODS :: Benchmark{"first fake methods of a server", Latency{FIRST_LIMIT, 10, complete_methods_first}}
METHODS_WITH_LOW_MEMORY :: Benchmark{"edit to fake methods while memory is low", Latency{20 * time.Millisecond, 1_000, complete_with_low_memory}}
METHODS_MEMORY :: Benchmark{"memory of a server that completes fake methods", Memory{LOW_MEMORY, complete_mixed_methods}}

@(private = "file")
REQUEST_LIMIT :: 5 * time.Millisecond
@(private = "file")
METHODS_LIMIT :: 8 * time.Millisecond
@(private = "file")
HUGE_WORKSPACE_LIMIT :: 10 * time.Millisecond
@(private = "file")
FIRST_LIMIT :: 10 * time.Millisecond

@(private = "file")
PROCEDURES_PER_PACKAGE :: 100

@(private = "file")
Typed :: struct {
	code:     string,
	expected: string,
}

@(private = "file")
MEMBERS := []Typed{{"p.", `"label":"curr_tok"`}, {"file.", `"label":"pkg_name"`}, {"if p.tok.", `"label":"ch"`}}
@(private = "file")
NAMES := []Typed{{"", `"label":"parse_file"`}, {"x := ", `"label":"file"`}, {"p.expr_level = ", `"label":"parse_file"`}}
@(private = "file")
ONE_LETTER := []Typed{{"s", `"additionalTextEdits"`}, {"x := f", `"additionalTextEdits"`}, {"r", `"additionalTextEdits"`}}
@(private = "file")
THREE_LETTERS := []Typed{{"spl", `"additionalTextEdits"`}, {"x: Bui", `"additionalTextEdits"`}, {"rea", `"additionalTextEdits"`}}

@(private = "file")
UNROLLED_LOOPS := []Typed {
	{"values: [8]int; #unroll for x in ", `"label":"values"`},
	{"values: []int; #unroll(4) for x in ", `"label":"values"`},
}

@(private = "file")
METHODS := []Typed {
	{"x: string; x.", `"label":"split"`},
	{"x: int; x.", `"label":"clamp"`},
	{"x: []u8; x.", `"label":"index_byte"`},
	{"x: [dynamic]int; x.", `"label":"append"`},
	{"x: f32; x.", `"label":"floor"`},
	{"x: ^u8; x.", `"label":"free"`},
	{"x: rawptr; x.", `"label":"free"`},
	{"x: map[string]int; x.", `"label":"delete_key"`},
	{"p.curr_tok.text.", `"label":"split"`},
}

@(private = "file")
RECEIVERS := []string {
	"x: string; x.", "x: int; x.", "x: f32; x.", "x: []u8; x.", "x: [dynamic]int; x.", "x: map[string]int; x.", "x: [3]f32; x.", "x: bool; x.",
	"x: ^int; x.", "x: rawptr; x.", "x: rl.Texture2D; x.", "x: rl.KeyboardKey; x.", "x: ^os.File; x.", "x: os.Error; x.", "x: rune; x.", "p.curr_tok.", "p.",
}

@(private = "file")
LETTER_COUNTS := []int{0, 1, 2, 2, 2, 3}

@(private = "file")
LETTERS := "abcdefghilmnoprstuvw"

mixed_methods :: proc() -> []Typed {
	state := rand.create(1)
	generator := rand.default_random_generator(&state)
	situations := make([dynamic]Typed)
	for receiver in RECEIVERS {
		for count in LETTER_COUNTS {
			letters := make([]u8, count)
			for &letter in letters {
				letter = LETTERS[rand.int_max(len(LETTERS), generator)]
			}
			append(&situations, Typed{strings.concatenate({receiver, string(letters)}), `"items"`})
		}
	}
	rand.shuffle(situations[:], generator)
	return situations[:]
}

@(private = "file")
complete_methods_first :: proc(recorder: ^Recorder) {
	situations := mixed_methods()
	for i := 0; next_sample(recorder); i += 1 {
		editor := open_editor()
		begin(recorder)
		type_code(editor, situations[i].code)
		complete(editor)
		end(recorder)
		recorder.is_failed ||= !strings.contains(editor.answer, situations[i].expected)
		close_editor(editor)
		free_all(context.temp_allocator)
	}
}

complete_with_low_memory :: proc(recorder: ^Recorder) {
	editor := open_editor(is_low_memory = true)
	defer close_editor(editor)
	ask_after_edits(recorder, editor, mixed_methods())
}

@(private = "file")
BEGINNINGS := []string{"gl", "sd", "im", "wg", "re", "cr", "ne", "as", "un", "fr", "ge", "se", "de", "ma", "pa", "co", "lo", "wr", "is", "to", "in", "op", "tr", "ha", "en", "dr", "st", "po", "al"}

@(private = "file")
complete_mixed_methods :: proc() {
	recorder := Recorder {
		samples = make([]time.Duration, 100),
	}
	state := rand.create(2)
	generator := rand.default_random_generator(&state)
	situations := make([]Typed, len(recorder.samples))
	for &situation in situations {
		situation = {strings.concatenate({rand.choice(RECEIVERS, generator), rand.choice(BEGINNINGS, generator)}), `"items"`}
	}
	complete_after_edit(&recorder, situations)
	assert(!recorder.is_failed)
}

@(private = "file")
Editor :: struct {
	server:    ^server.Server,
	directory: string,
	uri:       string,
	line:      u32,
	version:   int,
	typed:     int,
	last_id:   i64,
	answered:  sync.Sema,
	answer:    string,
}

@(private = "file")
shared_editor: ^Editor

@(private = "file")
EDITOR := Setup {
	build = proc() {
		shared_editor = open_editor()
	},
	tear_down = proc() {
		close_editor(shared_editor)
	},
}

@(private = "file")
usual_editor :: proc() -> ^Editor {
	use_setup(&EDITOR)
	return shared_editor
}

@(private = "file")
open_editor :: proc(package_count := 0, is_low_memory := false) -> ^Editor {
	editor := new(Editor)
	editor.directory = testkit.create_directory(nil)
	write_packages(editor.directory, package_count)
	testkit.configure_odin_root(editor.directory, ODIN_ROOT)
	take_answer :: proc(data: rawptr, body: string) {
		beginning := body[:min(len(body), 64)]
		if !strings.contains(beginning, `"id"`) || strings.contains(beginning, `"method"`) {
			return
		}
		editor := (^Editor)(data)
		delete(editor.answer, runtime.heap_allocator())
		editor.answer = strings.clone(body, runtime.heap_allocator())
		sync.post(&editor.answered)
	}
	editor.server = server.start({features.ALL, services.ALL, clamp(os.get_processor_core_count(), 2, 16), {editor, take_answer}, low_memory_machine() if is_low_memory else simulated_machine()})
	capabilities: lsp.Client_Capabilities
	capabilities.text_document.completion.completion_item = {
		snippets          = true,
		label_details     = true,
		commit_characters = true,
	}
	ask(editor, "initialize", lsp.Initialize_Params{root_uri = workspace.uri_from_path(editor.directory), capabilities = capabilities})

	code := real_code()
	first_import := strings.index(code, "\nimport ")
	code = strings.concatenate({code[:first_import], LARGE_IMPORTS, code[first_import:], LARGE_USES})
	place := strings.index(code, TYPED_AFTER) + len(TYPED_AFTER)
	code = strings.concatenate({code[:place], "\t\n", code[place:]})
	testkit.write_file(editor.directory, "main.odin", code)
	editor.uri = workspace.uri_from_path(testkit.path_in(editor.directory, "main.odin"))
	editor.line = u32(strings.count(code[:place], "\n"))
	server.post(editor.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{editor.uri, "odin", 0, code}}))
	type_code(editor, "InitWin")
	for {
		complete(editor)
		if strings.contains(editor.answer, `"label":"rl.InitWindow"`) {
			break
		}
		time.sleep(5 * time.Millisecond)
	}
	return editor
}

@(private = "file")
write_packages :: proc(directory: string, count: int) {
	for i in 0 ..< count {
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "package module_%d\n\n", i)
		if i % 2 == 0 {
			strings.write_string(&b, "import game \"../..\"\n\n")
		} else {
			fmt.sbprintf(&b, "import \"../module_%d\"\n\n", i - 1)
		}
		for number in 0 ..< PROCEDURES_PER_PACKAGE {
			fmt.sbprintf(&b, "split_%d_%d :: proc(count: int) -> int {{\n\treturn count\n}}\n\n", i, number)
		}
		testkit.write_file(directory, fmt.tprintf("modules/module_%d/module.odin", i), strings.to_string(b))
		free_all(context.temp_allocator)
	}
}

@(private = "file")
complete_among_many_packages :: proc(recorder: ^Recorder) {
	editor := open_editor(1_000)
	defer close_editor(editor)
	ask_after_edits(recorder, editor, {{"s", `"additionalTextEdits"`}, {"m", `"additionalTextEdits"`}, {"spl", `"strings.split"`}, {"split_li", `"strings.split_lines"`}})
}

@(private = "file")
close_editor :: proc(editor: ^Editor) {
	server.finish(editor.server)
	testkit.remove_directory(editor.directory)
}

@(private = "file")
ask :: proc(editor: ^Editor, method: string, params: any) {
	editor.last_id += 1
	server.post(editor.server, lsp.encode_request(editor.last_id, method, params, context.temp_allocator))
	sync.wait(&editor.answered)
}

@(private = "file")
type_code :: proc(editor: ^Editor, code: string) {
	editor.version += 1
	change := lsp.Content_Change{lsp.Range{{editor.line, 1}, {editor.line, u32(1 + editor.typed)}}, code}
	editor.typed = len(code)
	server.post(editor.server, lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{editor.uri, editor.version}, {change}}, context.temp_allocator))
}

@(private = "file")
complete :: proc(editor: ^Editor) {
	params := lsp.Completion_Params {
		text_document = {editor.uri},
		position      = {editor.line, u32(1 + editor.typed)},
	}
	params.ctx.trigger_kind = .Invoked
	ask(editor, "textDocument/completion", params)
}

@(private = "file")
complete_code :: proc(recorder: ^Recorder, situations: []Typed) {
	editor := usual_editor()
	for i := 0; next_sample(recorder); i += 1 {
		situation := situations[i % len(situations)]
		type_code(editor, situation.code)
		complete(editor)
		begin(recorder)
		complete(editor)
		end(recorder)
		recorder.is_failed ||= !strings.contains(editor.answer, situation.expected)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
complete_after_edit :: proc(recorder: ^Recorder, situations: []Typed) {
	ask_after_edits(recorder, usual_editor(), situations)
}

@(private = "file")
ask_after_edits :: proc(recorder: ^Recorder, editor: ^Editor, situations: []Typed) {
	for i := 0; next_sample(recorder); i += 1 {
		situation := situations[i % len(situations)]
		begin(recorder)
		type_code(editor, situation.code)
		complete(editor)
		end(recorder)
		recorder.is_failed ||= !strings.contains(editor.answer, situation.expected)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
complete_everything :: proc() {
	recorder := Recorder {
		samples = make([]time.Duration, 100),
	}
	situations := make([dynamic]Typed)
	for group in ([][]Typed{MEMBERS, NAMES, ONE_LETTER, THREE_LETTERS, METHODS}) {
		append(&situations, ..group)
	}
	complete_after_edit(&recorder, situations[:])
	assert(!recorder.is_failed)
}
