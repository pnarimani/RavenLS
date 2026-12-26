package session

import "../../src/lsp"
import "../../src/machine"
import "../../src/threads"
import "../../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

FIRST_REQUEST :: 10 * time.Millisecond
QUICK :: 5 * time.Millisecond
MEMBERS :: 8 * time.Millisecond
HELPFUL :: 10 * time.Millisecond
WHOLE_FILE :: 20 * time.Millisecond
LARGE_PACKAGE :: 500 * time.Millisecond
LOW_MEMORY :: 20 * time.Millisecond
MOST_WHILE_LOW :: 300 << 20
STARTS :: 5
BUSY_CORES :: 2.0
LISTENING :: 150 * time.Millisecond
LISTENED :: 3

PROJECT :: "be9d4cebda8ba53b8dc51e574dcb908ae41ac418"

FILES := []string {
	"src/syntax/parser/parser.odin",
	"src/sema/call.odin",
	"src/features/completion/methods.odin",
	"src/workspace/settings.odin",
	"src/server/documents.odin",
	"src/format/columns.odin",
	"src/compiler/graph.odin",
	"src/refactor/plan.odin",
}

DECLARATIONS := []Declaration {
	{"src/syntax/file.odin", "File", 100},
	{"src/syntax/file.odin", "tree", 40},
	{"src/request/request.odin", "Context", 60},
	{"src/trace/trace.odin", "zone", 60},
	{"src/workspace/settings.odin", "Settings", 25},
}

Run :: struct {
	binary, directory, chosen: string,
	has_failed, has_run:       bool,
	is_disturbed:              bool,
}

run: Run

main :: proc() {
	threads.set_urgency(.Interactive)
	started := time.tick_now()
	run.chosen = os.args[1] if len(os.args) > 1 else ""
	run.binary = os.get_env(BINARY_VARIABLE, context.allocator)
	if run.binary == "" {
		run.binary = DEFAULT_BINARY
	}
	run.binary, _ = os.get_absolute_path(run.binary, context.allocator)
	fmt.assertf(os.exists(run.binary), "%s does not exist: build it with make release", run.binary)
	execute(run.binary, "--version")
	run.directory = unpack_project()
	defer os.remove_all(run.directory)

	fmt.println(HEADER)
	if begins("open a project") {
		open_projects()
	}
	if is_any_chosen({"type", "read", "make mistakes", "search", "format"}) {
		editor := start_editor(run.binary, "plenty", run.directory)
		wait_for_index(editor)
		work(editor)
		show_memory("the most memory it took", most_memory_of(editor.server.process), memory_for_plenty())
		close_editor(editor)
	}
	if begins("work while memory is low") {
		work_with_low_memory()
	}
	fmt.printfln("\n%.1f s", time.duration_seconds(time.tick_since(started)))
	if run.is_disturbed {
		fmt.println("Other programs were busy, so these times are not reliable. Measure again when the computer is quiet.")
	}
	if !run.has_run {
		fmt.eprintfln("nothing is called %q", run.chosen)
	}
	if run.has_failed || !run.has_run {
		os.remove_all(run.directory)
		os.exit(1)
	}
}

@(private = "file")
unpack_project :: proc() -> string {
	created, error := os.make_directory_temp("", "ravenls-session-*", context.temp_allocator)
	fmt.assertf(error == nil, "could not create a directory: %v", error)
	directory := workspace.canonical_path(created, context.allocator)
	archive := strings.concatenate({directory, ".tar"}, context.temp_allocator)
	defer os.remove(archive)
	execute("git", "archive", "--format=tar", "--output", archive, PROJECT)
	execute("tar", "-xf", archive, "-C", directory)
	return directory
}

@(private = "file")
execute :: proc(command: ..string) {
	state, _, problem, error := os.process_exec({command = command}, context.temp_allocator)
	fmt.assertf(error == nil && state.exit_code == 0, "%s failed: %v %s", strings.join(command, " ", context.temp_allocator), error, string(problem))
}

@(private = "file")
is_any_chosen :: proc(names: []string) -> bool {
	for name in names {
		if is_chosen(name) {
			return true
		}
	}
	return false
}

is_chosen :: proc(name: string) -> bool {
	rest := run.chosen
	for part in strings.split_iterator(&rest, "|") {
		if strings.contains(name, part) {
			return true
		}
	}
	return run.chosen == ""
}

@(private = "file")
begins :: proc(name: string) -> bool {
	if !is_chosen(name) {
		return false
	}
	run.has_run = true
	cores := cores_used_by_others()
	run.is_disturbed ||= cores >= BUSY_CORES
	if cores >= BUSY_CORES {
		fmt.printfln("\n%s (other programs keep %.1f of %d cores busy)", name, cores, os.get_processor_core_count())
	} else {
		fmt.printfln("\n%s", name)
	}
	return true
}

@(private = "file")
cores_used_by_others :: proc() -> f64 {
	least := max(f64)
	for _ in 0 ..< LISTENED {
		busy_before, all_before := processor_ticks()
		time.sleep(LISTENING)
		busy, all := processor_ticks()
		cores := f64(busy - busy_before) / f64(max(all - all_before, 1)) * f64(os.get_processor_core_count())
		least = min(least, cores)
		if least < BUSY_CORES {
			break
		}
	}
	return least
}

@(private = "file")
show :: proc(actions: ..^Action) {
	for action in actions {
		fmt.println(describe(action^, context.temp_allocator))
		run.has_failed ||= summarize(action^).verdict != .Passed
	}
}

@(private = "file")
show_memory :: proc(name: string, taken, limit: int) {
	is_fine := taken > 0 && taken <= limit
	fmt.printfln("\n  %-54s %9d MB %27d MB         %s", name, taken >> 20, limit >> 20, "ok" if is_fine else "TOO MUCH")
	run.has_failed ||= !is_fine
}

@(private = "file")
memory_for_plenty :: proc() -> int {
	total := machine.THIS.read(nil).total_memory
	return clamp(total / 8, machine.LEAST_FOR_CACHES, machine.MOST_FOR_CACHES)
}

@(private = "file")
new_action :: proc(name: string, limit: time.Duration) -> ^Action {
	return new_clone(Action{name = name, limit = limit})
}

keep_example :: proc(action: ^Action, place, wanted: string, reply: Reply) {
	if action.example == "" {
		action.example = fmt.aprintf("%q in %q: %s", wanted, place, reply.body[:min(len(reply.body), 200)])
	}
}

@(private = "file")
wait_for_index :: proc(editor: ^Editor) -> (arrived: time.Tick) {
	for {
		reply, ok := wait_for_reply(editor.server, ask(editor.server, "workspace/symbol", lsp.Workspace_Symbol_Params{"Semantic_Tokens_Delta"}))
		fmt.assertf(ok, "the index was never ready")
		if strings.contains(reply.body, `"name":"Semantic_Tokens_Delta"`) {
			return reply.arrived
		}
		time.sleep(time.Millisecond)
	}
}

@(private = "file")
open_projects :: proc() {
	coloured := new_action("start the server, until the open file is coloured", 100 * time.Millisecond)
	hover := new_action("hover at once in the new window", FIRST_REQUEST)
	indexed := new_action("start the server, until every symbol can be found", 200 * time.Millisecond)
	for _ in 0 ..< STARTS {
		editor := start_editor(run.binary, "plenty", run.directory)
		server := editor.server
		document := open_document(editor, FILES[0])
		name := names_in(code_of(document), 1, context.temp_allocator)[0]
		asked := time.tick_now()
		hover_id := ask_at(document, "textDocument/hover", name.offset)
		colours_id := ask_for_colours(document)
		hovered, _ := wait_for_reply(server, hover_id)
		record(hover, elapsed_since(hovered, asked), is_filled(hovered))
		colours, _ := wait_for_reply(server, colours_id)
		record(coloured, elapsed_since(colours, server.started), is_filled(colours))
		record(indexed, time.tick_diff(server.started, wait_for_index(editor)), true)
		close_document(document)
		close_editor(editor)
		free_all(context.temp_allocator)
	}
	show(coloured, hover, indexed)
}

@(private = "file")
work :: proc(editor: ^Editor) {
	if begins("read code") {
		reading := Reading {
			open       = new_action("open a file, until it is coloured", WHOLE_FILE),
			hover      = new_action("hover over a name", QUICK),
			definition = new_action("find the definition of a name", QUICK),
			jump       = new_action("go to a definition, until that file is coloured", 15 * time.Millisecond),
			cursor     = new_action("move the cursor, until the light bulb shows", HELPFUL),
		}
		read_files(editor, reading, FILES, 15)
		show(reading.open, reading.hover, reading.definition, reading.jump, reading.cursor)
	}
	if begins("type code") {
		typing := new_typing(QUICK, MEMBERS, HELPFUL, WHOLE_FILE)
		type_statements(editor, typing, FILES[:4], 3)
		show(typing.names, typing.members, typing.parameters, typing.colours, typing.bulb)
	}
	if begins("make mistakes") {
		is_plugged_in := machine.THIS.read(nil).power != .Battery
		limit := 200 * time.Millisecond if is_plugged_in else 300 * time.Millisecond
		shown := new_action("a mistake in a small package, until it is underlined", limit)
		gone := new_action("its correction, until the underline is gone", limit)
		make_mistakes(editor, shown, gone, "src/features/hover/hover.odin", 5)
		shown_in_large := new_action("a mistake in our largest package, until underlined", LARGE_PACKAGE)
		gone_in_large := new_action("its correction, until the underline is gone", LARGE_PACKAGE)
		make_mistakes(editor, shown_in_large, gone_in_large, "src/sema/call.odin", 5)
		show(shown, gone, shown_in_large, gone_in_large)
	}
	if begins("search") {
		symbols := new_action("search for a symbol, letter by letter", HELPFUL)
		search_symbols(editor, symbols, {"parse_file", "Settings", "limits_for"})
		find := new_action("find every use of a name", time.Second)
		rename := new_action("rename it everywhere", time.Second)
		find_and_rename(editor, find, rename, DECLARATIONS)
		show(symbols, find, rename)
	}
	if begins("format") {
		tidied := new_action("format an untidy file", HELPFUL)
		format_untidy_files(editor, tidied, FILES)
		show(tidied)
	}
}

@(private = "file")
work_with_low_memory :: proc() {
	editor := start_editor(run.binary, "low", run.directory)
	wait_for_index(editor)
	typing := new_typing(LOW_MEMORY, LOW_MEMORY, LOW_MEMORY, LOW_MEMORY)
	reading := Reading {
		hover      = new_action("hover over a name", LOW_MEMORY),
		definition = new_action("find the definition of a name", LOW_MEMORY),
		cursor     = new_action("move the cursor, until the light bulb shows", LOW_MEMORY),
	}
	find := new_action("find every use of a name", time.Second)
	read_files(editor, reading, FILES, 5)
	type_statements(editor, typing, FILES[:1], 3)
	find_and_rename(editor, find, nil, DECLARATIONS[:2])
	show(reading.hover, reading.definition, reading.cursor, typing.names, typing.members, find)
	show_memory("the most memory it took", most_memory_of(editor.server.process), MOST_WHILE_LOW)
	close_editor(editor)
}

@(private = "file")
new_typing :: proc(names, members, helpful, whole_file: time.Duration) -> Typing {
	return {
		names      = new_action("type a name, until it is offered", names),
		members    = new_action("type a member after a dot, until it is offered", members),
		parameters = new_action("type ( or a comma, until the parameters show", helpful),
		colours    = new_action("finish a word, until the colours are right", whole_file),
		bulb       = new_action("finish a word, until the light bulb shows", helpful),
	}
}
