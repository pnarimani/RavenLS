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
EDIT_AMONG_MANY_PACKAGES :: Benchmark{"edit to auto import among 1,000 packages that import each other", Latency{HUGE_WORKSPACE_LIMIT, 500, complete_among_many_packages}}
COMPLETION_MEMORY :: Benchmark{"memory of a server that completes", Memory{LOW_MEMORY, complete_everything}}
EDIT_TO_MIXED_METHODS :: Benchmark{"edit to fake methods with 0 to 3 letters on changing receivers", Latency{METHODS_LIMIT, 1_000, proc(recorder: ^Recorder) {complete_after_edit(recorder, mixed_methods())}}}
FIRST_METHODS :: Benchmark{"first fake methods of a server", Latency{FIRST_LIMIT, 10, complete_methods_first}}
METHODS_WITH_LOW_MEMORY :: Benchmark{"edit to fake methods while memory is low", Latency{20 * time.Millisecond, 1_000, complete_with_low_memory}}
METHODS_MEMORY :: Benchmark{"memory of a server that completes fake methods", Memory{LOW_MEMORY, complete_mixed_methods}}
OTHER_SYSTEM_ONE_LETTER :: Benchmark{"edit to auto import in a file of another system", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, ONE_LETTER, OTHER_SYSTEM)}}}
OTHER_SYSTEM_METHODS :: Benchmark{"edit to fake methods in a file of another system", Latency{METHODS_LIMIT, 1_000, proc(recorder: ^Recorder) {complete_after_edit(recorder, METHODS, OTHER_SYSTEM)}}}
TWO_SYSTEMS_ONE_LETTER :: Benchmark{"edit to auto import in a file two systems share", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, ONE_LETTER, TWO_SYSTEMS)}}}
TWO_SYSTEMS_METHODS :: Benchmark{"edit to fake methods in a file two systems share", Latency{METHODS_LIMIT, 1_000, proc(recorder: ^Recorder) {complete_after_edit(recorder, METHODS, TWO_SYSTEMS)}}}
DEBUG_BRANCH_ONE_LETTER :: Benchmark{"edit to auto import in a debug branch", Latency{REQUEST_LIMIT, 500, proc(recorder: ^Recorder) {complete_after_edit(recorder, ONE_LETTER, DEBUG_BRANCH)}}}
DEBUG_BRANCH_METHODS :: Benchmark{"edit to fake methods in a debug branch", Latency{METHODS_LIMIT, 1_000, proc(recorder: ^Recorder) {complete_after_edit(recorder, METHODS, DEBUG_BRANCH)}}}
FIRST_IN_ANOTHER_SYSTEM :: Benchmark{"first auto import in a file of another system", Latency{FIRST_LIMIT, 10, complete_first_in_another_system}}
OTHER_SYSTEMS_MEMORY :: Benchmark{"memory of a server that completes for two systems", Memory{LOW_MEMORY, complete_for_another_system}}

@(private = "file")
Place :: struct {
	package_count: int,
	settings:      string,
	file:          string,
	branch:        string,
	only_there:    Typed,
}

@(private = "file")
HERE :: Place{file = "main.odin"}
@(private = "file")
OTHER_SYSTEM :: Place{settings = `"target": "darwin_arm64"`, file = "main_windows.odin", only_there = {"GetModuleHand", `GetModuleHandleW"`}}
@(private = "file")
TWO_SYSTEMS :: Place{settings = `"target": "darwin_arm64", "profiles": {"windows": {"target": "windows_amd64"}}`, file = "main.odin"}
@(private = "file")
DEBUG_BRANCH :: Place{file = "main.odin", branch = "when ODIN_DEBUG"}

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

@(private = "file")
mixed_methods :: proc() -> []Typed {
	rand.reset(1)
	situations := make([dynamic]Typed)
	for receiver in RECEIVERS {
		for count in LETTER_COUNTS {
			letters := make([]u8, count)
			for &letter in letters {
				letter = LETTERS[rand.int_max(len(LETTERS))]
			}
			append(&situations, Typed{strings.concatenate({receiver, string(letters)}), `"items"`})
		}
	}
	rand.shuffle(situations[:])
	return situations[:]
}

@(private = "file")
complete_methods_first :: proc(recorder: ^Recorder) {
	situations := mixed_methods()
	recorder.skipped = WARMUP_COUNT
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
	simulated.pressure = .Low
	defer simulated.pressure = .Plenty
	complete_after_edit(recorder, mixed_methods())
}

@(private = "file")
BEGINNINGS := []string{"gl", "sd", "im", "wg", "re", "cr", "ne", "as", "un", "fr", "ge", "se", "de", "ma", "pa", "co", "lo", "wr", "is", "to", "in", "op", "tr", "ha", "en", "dr", "st", "po", "al"}

@(private = "file")
complete_mixed_methods :: proc() {
	recorder := Recorder {
		samples = make([]time.Duration, 4_000),
	}
	rand.reset(2)
	situations := make([]Typed, len(recorder.samples) + WARMUP_COUNT)
	for &situation in situations {
		situation = {strings.concatenate({rand.choice(RECEIVERS), rand.choice(BEGINNINGS)}), `"items"`}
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
	indent:    u32,
	version:   int,
	typed:     int,
	last_id:   i64,
	answered:  sync.Sema,
	answer:    string,
}

@(private = "file")
open_editor :: proc(place := HERE) -> ^Editor {
	editor := new(Editor)
	editor.directory = testkit.create_directory(nil)
	write_packages(editor.directory, place.package_count)
	testkit.configure_odin_root(editor.directory, ODIN_ROOT, place.settings)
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
	editor.server = server.start({features.ALL, services.ALL, clamp(os.get_processor_core_count(), 2, 16), {editor, take_answer}, simulated_machine()})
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
	after := strings.index(code, TYPED_AFTER) + len(TYPED_AFTER)
	opened, closed := "", ""
	editor.indent = 1
	if place.branch != "" {
		opened, closed = fmt.tprintf("\t%s {{\n", place.branch), "\t}\n"
		editor.indent = 2
	}
	typed_line := strings.concatenate({opened, strings.repeat("\t", int(editor.indent)), "\n", closed})
	code = strings.concatenate({code[:after], typed_line, code[after:]})
	testkit.write_file(editor.directory, place.file, code)
	editor.uri = workspace.uri_from_path(testkit.path_in(editor.directory, place.file))
	editor.line = u32(strings.count(code[:after], "\n") + strings.count(opened, "\n"))
	server.post(editor.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{editor.uri, "odin", 0, code}}))
	type_code(editor, "InitWin")
	for {
		complete(editor)
		if strings.contains(editor.answer, `"label":"rl.InitWindow"`) {
			break
		}
		time.sleep(5 * time.Millisecond)
	}
	if place.only_there.code != "" {
		type_code(editor, place.only_there.code)
		for {
			complete(editor)
			if strings.contains(editor.answer, place.only_there.expected) {
				break
			}
			time.sleep(5 * time.Millisecond)
		}
	} else if place.settings != "" {
		time.sleep(time.Second)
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
	complete_after_edit(recorder, {{"s", `"additionalTextEdits"`}, {"m", `"additionalTextEdits"`}, {"spl", `"strings.split"`}, {"split_li", `"strings.split_lines"`}}, {file = "main.odin", package_count = 1_000})
}

@(private = "file")
complete_first_in_another_system :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT
	for i := 0; next_sample(recorder); i += 1 {
		editor := open_editor({settings = OTHER_SYSTEM.settings, file = OTHER_SYSTEM.file})
		situation := ONE_LETTER[i % len(ONE_LETTER)]
		begin(recorder)
		type_code(editor, situation.code)
		complete(editor)
		end(recorder)
		recorder.is_failed ||= !strings.contains(editor.answer, situation.expected)
		close_editor(editor)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
complete_for_another_system :: proc() {
	recorder := Recorder {
		samples = make([]time.Duration, 100),
	}
	situations := make([dynamic]Typed)
	for group in ([][]Typed{ONE_LETTER, THREE_LETTERS, METHODS}) {
		append(&situations, ..group)
	}
	complete_after_edit(&recorder, situations[:], OTHER_SYSTEM)
	assert(!recorder.is_failed)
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
	change := lsp.Content_Change{lsp.Range{{editor.line, editor.indent}, {editor.line, editor.indent + u32(editor.typed)}}, code}
	editor.typed = len(code)
	server.post(editor.server, lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{editor.uri, editor.version}, {change}}, context.temp_allocator))
}

@(private = "file")
complete :: proc(editor: ^Editor) {
	params := lsp.Completion_Params {
		text_document = {editor.uri},
		position      = {editor.line, editor.indent + u32(editor.typed)},
	}
	params.ctx.trigger_kind = .Invoked
	ask(editor, "textDocument/completion", params)
}

@(private = "file")
complete_code :: proc(recorder: ^Recorder, situations: []Typed) {
	editor := open_editor()
	defer close_editor(editor)
	for i := 0; next_sample(recorder); i += 1 {
		situation := situations[i % len(situations)]
		type_code(editor, situation.code)
		complete(editor)
		fmt.assertf(strings.contains(editor.answer, situation.expected), "%q offers no %s", situation.code, situation.expected)
		for repeat := 0; repeat < 10 && next_sample(recorder); repeat += 1 {
			begin(recorder)
			complete(editor)
			end(recorder)
			recorder.is_failed ||= !strings.contains(editor.answer, situation.expected)
			free_all(context.temp_allocator)
		}
	}
}

@(private = "file")
complete_after_edit :: proc(recorder: ^Recorder, situations: []Typed, place := HERE) {
	editor := open_editor(place)
	defer close_editor(editor)
	if recorder.is_timed {
		for situation in situations {
			type_code(editor, situation.code)
			complete(editor)
			free_all(context.temp_allocator)
		}
	}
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
