package bench

import "../src/lsp"
import "../src/threads"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

TIMES :: 5
BUSY_CORES :: 2.0
LISTENING :: 150 * time.Millisecond
LISTENED :: 3

READ, TYPE, TYPE_ELSEWHERE :: "read code", "type code", "type code for another platform"
MISTAKES, SYMBOLS, FORMAT :: "make mistakes", "search for symbols", "format"

@(private = "file")
PARTS_OF_WORK := []string{READ, TYPE, TYPE_ELSEWHERE, MISTAKES, SYMBOLS, FORMAT}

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
	if begins("search the project for the first time") {
		search_at_first()
	}
	if is_any_chosen(PARTS_OF_WORK) {
		editor := start_editor(run.binary, "plenty", run.directory)
		wait_for_index(editor)
		work(editor)
		show_memory("the most memory it took", most_memory_of(editor.server.process), most_while_plenty())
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
new_action :: proc(name: string, limit: time.Duration) -> ^Action {
	return new_clone(Action{name = name, limit = limit})
}

@(private = "file")
wait_for_index :: proc(editor: ^Editor) -> (arrived: time.Tick) {
	document := open_document(editor, RARELY_USED.path)
	defer close_document(document)
	params := lsp.Rename_Params{{document.uri}, position_in(document, offset_of(document, RARELY_USED)), "renamed"}
	for {
		reply, ok := wait_for_reply(editor.server, ask(editor.server, "textDocument/rename", params))
		fmt.assertf(ok, "the index was never ready")
		if is_answered(reply) {
			return reply.arrived
		}
		time.sleep(time.Millisecond)
	}
}

@(private = "file")
open_projects :: proc() {
	coloured := new_action("start the server, until the open file is coloured", START)
	hover := new_action("hover at once in the new window", FIRST_REQUEST)
	indexed := new_action("start the server, until everything can be renamed", INDEX)
	for _ in 0 ..< TIMES {
		editor := start_editor(run.binary, "plenty", run.directory)
		server := editor.server
		place := DEFINED[0]
		document := open_document(editor, place.path)
		asked := time.tick_now()
		hover_id := ask_for_hover(document, offset_of(document, place))
		colours_id := ask_for_colours(document)
		hovered, _ := wait_for_reply(server, hover_id)
		record_answer(hover, elapsed_since(hovered, asked), is_filled(hovered), place, hovered)
		colours, _ := wait_for_reply(server, colours_id)
		record_answer(coloured, elapsed_since(colours, server.started), is_filled(colours), place, colours)
		record(indexed, time.tick_diff(server.started, wait_for_index(editor)), true)
		close_document(document)
		close_editor(editor)
		free_all(context.temp_allocator)
	}
	show(coloured, hover, indexed)
}

@(private = "file")
search_at_first :: proc() {
	find := new_action("find every use of our most used type", SEARCH)
	rename := new_action("rename it everywhere", SEARCH)
	for _ in 0 ..< TIMES {
		for action in ([]^Action{find, rename}) {
			editor := start_editor(run.binary, "plenty", run.directory)
			wait_for_index(editor)
			find_uses(editor, action, MOST_USED, "" if action == find else "Renamed_File")
			close_editor(editor)
		}
	}
	show(find, rename)
}

@(private = "file")
work :: proc(editor: ^Editor) {
	if begins(READ) {
		open := new_action("open our largest file, until it is coloured", WHOLE_FILE)
		jump := new_action("go to a definition in a large library file", JUMP)
		open_files(editor, open, LARGEST_FILE, TIMES)
		go_to_definitions(editor, jump, IN_LARGE_LIBRARY, TIMES)
		show(open, jump)
		ask_questions(editor, QUICK, HELPFUL, TIMES)
	}
	if begins(TYPE) {
		type_statements(editor, TYPED, QUICK, MEMBERS, HELPFUL, WHOLE_FILE)
	}
	if begins(TYPE_ELSEWHERE) {
		type_statements(editor, TYPED_FOR_ANOTHER_PLATFORM, QUICK, MEMBERS, HELPFUL, WHOLE_FILE)
	}
	if begins(MISTAKES) {
		shown := new_action("a mistake in our largest package, until underlined", MISTAKE)
		gone := new_action("its correction, until the underline is gone", MISTAKE)
		make_mistakes(editor, shown, gone, MISTAKEN, TIMES)
		show(shown, gone)
	}
	if begins(SYMBOLS) {
		symbols := new_action("type two letters that many symbols contain", HELPFUL)
		search_symbols(editor, symbols, SEARCHED, TIMES)
		show(symbols)
	}
	if begins(FORMAT) {
		tidied := new_action("format our largest file without its indentation", HELPFUL)
		format_files(editor, tidied, LARGEST_FILE, TIMES)
		show(tidied)
	}
}

@(private = "file")
work_with_low_memory :: proc() {
	editor := start_editor(run.binary, "low", run.directory)
	wait_for_index(editor)
	find := new_action("find every use of our most used type", SEARCH)
	find_uses(editor, find, MOST_USED)
	show(find)
	ask_questions(editor, LOW_MEMORY, LOW_MEMORY, TIMES)
	type_statements(editor, TYPED[:2], LOW_MEMORY, LOW_MEMORY, LOW_MEMORY, LOW_MEMORY)
	show_memory("the most memory it took", most_memory_of(editor.server.process), MOST_WHILE_LOW)
	close_editor(editor)
}

@(private = "file")
ask_questions :: proc(editor: ^Editor, quick, helpful: time.Duration, times: int) {
	hover := new_action("edit, then hover over a name", quick)
	definition := new_action("edit, then find the definition of a name", quick)
	bulb := new_action("edit, until the light bulb shows", helpful)
	ask_after_edits(editor, hover, ask_for_hover, HOVERED, times)
	ask_after_edits(editor, definition, ask_for_definition, DEFINED, times)
	ask_after_edits(editor, bulb, ask_for_light_bulb, LIT, times)
	show(hover, definition, bulb)
}

@(private = "file")
type_statements :: proc(editor: ^Editor, statements: []Place, names, members, helpful, whole_file: time.Duration) {
	typing := Typing {
		names      = new_action("type a name, until it is offered", names),
		members    = new_action("type a member after a dot, until it is offered", members),
		parameters = new_action("type ( or a comma, until the parameters show", helpful),
		colours    = new_action("finish a word, until the colours are right", whole_file),
		bulb       = new_action("finish a word, until the light bulb shows", helpful),
	}
	for statement in statements {
		type_statement(editor, typing, statement)
	}
	show(typing.names, typing.members, typing.parameters, typing.colours, typing.bulb)
}
