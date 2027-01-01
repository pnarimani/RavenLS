package bench

import "../src/lsp"
import "../src/trace"
import "../tests/testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

WARM_UP :: 20
RUNS :: 200

@(private = "file")
OBJECT_FILES :: 300
@(private = "file")
OBJECT_RUNS :: 20
@(private = "file")
SWITCHED_FILES :: 2000
@(private = "file")
SWITCH_RUNS :: 10
@(private = "file")
FEWEST_USAGES :: 20

@(private = "file")
FEWEST_CREATIONS :: 1

Kind :: enum {
	Completion,
	Members,
	Hover,
	Tokens,
	Hints,
	Burst,
	References,
	Rename,
	Implementations,
	Start_To_Answer,
	Start_To_Index,
	Second_Start_To_Index,
	Save,
	Delete_Objects,
	Switch_Branch,
}

Scenario :: struct {
	name: string,
	kind: Kind,
}

SCENARIOS := []Scenario {
	{"edit to completion", .Completion},
	{"edit to members", .Members},
	{"edit to hover", .Hover},
	{"edit to tokens", .Tokens},
	{"edit to hints", .Hints},
	{"burst", .Burst},
	{"references", .References},
	{"rename", .Rename},
	{"implementations", .Implementations},
	{"start to first answer", .Start_To_Answer},
	{"start to covering index", .Start_To_Index},
	{"second start to covering index", .Second_Start_To_Index},
	{"save 1 file", .Save},
	{"delete 300 object files", .Delete_Objects},
	{"switch branch", .Switch_Branch},
}

find_scenario :: proc(name: string) -> (found: Scenario, ok: bool) {
	for candidate in SCENARIOS {
		if candidate.name == name {
			return candidate, true
		}
	}
	return
}

@(private = "file")
Samples :: struct {
	times:        [dynamic]time.Duration,
	longest_turn: i64,
	stats: i64,
	reads: i64,
	lists: i64,
	serving: i64,
}

measure :: proc(chosen: Workspace, scenario: Scenario) -> (result: Result) {
	result = {workspace = chosen.name, scenario = scenario.name}
	editor := open_editor(chosen)
	samples: Samples
	if editor.failure == "" {
		switch scenario.kind {
		case .Completion, .Members, .Hover, .Tokens, .Hints, .Burst, .References, .Rename, .Implementations:
			measure_requests(editor, chosen, scenario.kind, &samples)
		case .Start_To_Answer, .Start_To_Index, .Second_Start_To_Index:
			measure_starts(editor, chosen, scenario.kind, &samples)
		case .Save:
			measure_saves(editor, chosen, &samples)
		case .Delete_Objects:
			measure_deletes(editor, chosen, &samples)
		case .Switch_Branch:
			measure_switches(editor, chosen, &samples)
		}
	}
	result.failure = editor.failure
	result.runs = len(samples.times)
	if result.runs == 0 {
		return
	}
	slice.sort(samples.times[:])
	result.p50_ms = percentile(samples.times[:], 50)
	result.p99_ms = percentile(samples.times[:], 99)
	result.longest_owner_turn_ms = f64(samples.longest_turn) / 1000
	result.peak_memory_mib = f64(peak_memory()) / (1 << 20)
	result.stats_per_run = f64(samples.stats) / f64(result.runs)
	result.reads_per_run = f64(samples.reads) / f64(result.runs)
	result.lists_per_run = f64(samples.lists) / f64(result.runs)
	result.serving_calls_per_run = f64(samples.serving) / f64(result.runs)
	return
}

@(private = "file")
percentile :: proc(sorted: []time.Duration, percent: int) -> f64 {
	return time.duration_milliseconds(sorted[min(len(sorted) - 1, len(sorted) * percent / 100)])
}

@(private = "file")
take_counts :: proc(samples: ^Samples) {
	samples.stats += trace.counted(.Stats)
	samples.reads += trace.counted(.Reads)
	samples.lists += trace.counted(.Lists)
	samples.serving += trace.counted(.Calls_While_Serving)
	samples.longest_turn = max(samples.longest_turn, trace.counted(.Longest_Owner_Turn))
}

@(private = "file")
record :: proc(samples: ^Samples, started, ended: time.Tick) {
	append(&samples.times, time.tick_diff(started, ended))
}

@(private = "file")
variants_of :: proc(chosen: Workspace, kind: Kind) -> [2]string {
	#partial switch kind {
	case .Completion:
		return chosen.edits.completion
	case .Members:
		return chosen.edits.members
	case .Hover:
		return chosen.edits.hover
	}
	return chosen.edits.plain
}

@(private = "file")
measure_requests :: proc(editor: ^Editor, chosen: Workspace, kind: Kind, samples: ^Samples) {
	variants := variants_of(chosen, kind)
	start_server(editor)
	defer stop_server(editor)
	open_document(editor, variants[0])
	wait_for_index(editor)
	referenced: lsp.Text_Document_Position_Params
	if kind == .References || kind == .Rename || kind == .Implementations {
		place := chosen.created if kind == .Implementations else chosen.referenced
		code := whole_text(editor)
		if place.document != editor.document {
			path, _ := os.join_path({editor.directory, place.document}, context.allocator)
			data, _ := os.read_entire_file(path, context.allocator)
			code = string(data)
		}
		position, found := position_of(editor, code, place.text)
		if !found {
			editor.failure = fmt.aprintf("%s has no %q", place.document, place.text)
			return
		}
		referenced = {identifier(editor, place.document), position}
	}
	for run in 0 ..< WARM_UP + RUNS {
		if editor.failure != "" {
			return
		}
		if run == WARM_UP {
			trace.reset_counts()
		}
		message := change_line(editor, variants[(run + 1) % 2])
		started := time.tick_now()
		editor.client.transport.send(editor.client.transport.data, message)
		ended := ask_and_wait(editor, chosen, kind, referenced)
		if run >= WARM_UP {
			record(samples, started, ended)
		}
		testkit.forget_messages(editor.client)
	}
	take_counts(samples)
}

@(private = "file")
ask_and_wait :: proc(editor: ^Editor, chosen: Workspace, kind: Kind, referenced: lsp.Text_Document_Position_Params) -> time.Tick {
	document := identifier(editor, editor.document)
	whole := lsp.Range{{0, 0}, {u32(strings.count(editor.before, "\n") + strings.count(editor.after, "\n") + 2), 0}}
	#partial switch kind {
	case .Completion, .Members:
		return finish(editor, ask(editor, "textDocument/completion", lsp.Text_Document_Position_Params{document, cursor_at_end(editor)}), `"label"`)
	case .Hover:
		column := strings.index(editor.current, chosen.edits.hovered) + 1
		return finish(editor, ask(editor, "textDocument/hover", lsp.Text_Document_Position_Params{document, {u32(editor.line), u32(column)}}), `"contents"`)
	case .Tokens:
		return finish(editor, ask(editor, "textDocument/semanticTokens/full", lsp.Text_Document_Params{document}), `"data"`)
	case .Hints:
		return finish(editor, ask(editor, "textDocument/inlayHint", lsp.Inlay_Hint_Params{document, whole}), `"position"`)
	case .References:
		params := lsp.Reference_Params{text_document = referenced.text_document, position = referenced.position}
		params.ctx.include_declaration = true
		return finish(editor, ask(editor, "textDocument/references", params), `"uri"`, FEWEST_USAGES)
	case .Implementations:
		return finish(editor, ask(editor, "textDocument/implementation", lsp.Implementation_Params{text_document = referenced.text_document, position = referenced.position}), `"uri"`, FEWEST_CREATIONS)
	case .Rename:
		return finish(editor, ask(editor, "textDocument/rename", lsp.Rename_Params{referenced.text_document, referenced.position, "renamed_value"}), `"newText"`, FEWEST_USAGES)
	}
	action_params := lsp.Code_Action_Params{text_document = document, range = {cursor_at_end(editor), cursor_at_end(editor)}}
	ids := [?]i64 {
		ask(editor, "textDocument/semanticTokens/full", lsp.Text_Document_Params{document}),
		ask(editor, "textDocument/inlayHint", lsp.Inlay_Hint_Params{document, whole}),
		ask(editor, "textDocument/documentSymbol", lsp.Text_Document_Params{document}),
		ask(editor, "textDocument/documentHighlight", lsp.Text_Document_Position_Params{document, {u32(editor.line), 2}}),
		ask(editor, "textDocument/codeAction", action_params),
	}
	wanted := [?]string{`"data"`, `"position"`, `"name"`, `"range"`, ""}
	latest: time.Tick
	for id, i in ids {
		arrived := finish(editor, id, wanted[i])
		if latest == {} || time.tick_diff(latest, arrived) > 0 {
			latest = arrived
		}
	}
	return latest
}

@(private = "file")
finish :: proc(editor: ^Editor, id: i64, wanted := "", times := 1) -> time.Tick {
	result, arrived := answer_of(editor, id)
	if editor.failure == "" && wanted != "" && strings.count(result, wanted) < times {
		editor.failure = fmt.aprintf("an answer after %q holds %s fewer than %d times: %s", editor.current, wanted, times, result[:min(len(result), 200)])
	}
	return arrived
}

@(private = "file")
first_completion :: proc(editor: ^Editor) -> time.Tick {
	return finish(editor, ask(editor, "textDocument/completion", lsp.Text_Document_Position_Params{identifier(editor, editor.document), cursor_at_end(editor)}), `"label"`)
}

@(private = "file")
measure_starts :: proc(editor: ^Editor, chosen: Workspace, kind: Kind, samples: ^Samples) {
	if kind == .Second_Start_To_Index {
		editor.index_cache, _ = os.join_path({editor.directory, "..", "index_cache"}, context.allocator)
		os.remove_all(editor.index_cache)
		start_server(editor)
		open_document(editor, chosen.edits.completion[0])
		wait_for_index(editor)
		time.sleep(2 * time.Second)
		stop_server(editor)
	}
	for _ in 0 ..< chosen.start_runs {
		if editor.failure != "" {
			return
		}
		trace.reset_counts()
		started := time.tick_now()
		start_server(editor)
		open_document(editor, chosen.edits.completion[0])
		if kind == .Start_To_Answer {
			record(samples, started, first_completion(editor))
		} else {
			wait_for_index(editor)
			record(samples, started, time.tick_now())
		}
		take_counts(samples)
		stop_server(editor)
	}
}

@(private = "file")
measure_saves :: proc(editor: ^Editor, chosen: Workspace, samples: ^Samples) {
	variants := chosen.edits.completion
	start_server(editor)
	defer stop_server(editor)
	open_document(editor, variants[0])
	wait_for_index(editor)
	path, _ := os.join_path({editor.directory, editor.document}, context.allocator)
	begin_modifying(editor)
	defer end_modifying(editor)
	defer restore(editor, path, editor.original)
	for run in 0 ..< WARM_UP + RUNS {
		if editor.failure != "" {
			return
		}
		if run == WARM_UP {
			trace.reset_counts()
		}
		message := change_line(editor, variants[(run + 1) % 2])
		editor.client.transport.send(editor.client.transport.data, message)
		if os.write_entire_file(path, whole_text(editor)) != nil {
			editor.failure = "could not save the document"
			return
		}
		started := time.tick_now()
		testkit.notify(editor.client, "textDocument/didSave", lsp.Text_Document_Params{identifier(editor, editor.document)})
		ended := first_completion(editor)
		if run >= WARM_UP {
			record(samples, started, ended)
		}
		testkit.forget_messages(editor.client)
	}
	take_counts(samples)
}

@(private = "file")
restore :: proc(editor: ^Editor, path, content: string) {
	if os.write_entire_file(path, content) != nil {
		editor.failure = fmt.aprintf("could not restore %s", path)
	}
}

@(private = "file")
measure_deletes :: proc(editor: ^Editor, chosen: Workspace, samples: ^Samples) {
	start_server(editor)
	defer stop_server(editor)
	open_document(editor, chosen.edits.completion[0])
	wait_for_index(editor)
	folder, _ := os.join_path({editor.directory, "objects"}, context.allocator)
	defer os.remove_all(folder)
	paths := make([]string, OBJECT_FILES)
	for &path, i in paths {
		path = fmt.aprintf("objects/object_%03d.o", i)
	}
	for _ in 0 ..< OBJECT_RUNS {
		if editor.failure != "" {
			return
		}
		_ = os.make_directory_all(folder)
		for path in paths {
			full, _ := os.join_path({editor.directory, path}, context.temp_allocator)
			_ = os.write_entire_file(full, "object")
		}
		tell_changed(editor, paths, .Created)
		first_completion(editor)
		time.sleep(100 * time.Millisecond)
		trace.reset_counts()
		for path in paths {
			full, _ := os.join_path({editor.directory, path}, context.temp_allocator)
			_ = os.remove(full)
		}
		started := time.tick_now()
		tell_changed(editor, paths, .Deleted)
		record(samples, started, first_completion(editor))
		time.sleep(100 * time.Millisecond)
		take_counts(samples)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
tell_changed :: proc(editor: ^Editor, paths: []string, type: lsp.File_Change_Type) {
	events := make([]lsp.File_Event, len(paths))
	for path, i in paths {
		events[i] = {identifier(editor, path).uri, type}
	}
	testkit.notify(editor.client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})
}

@(private = "file")
measure_switches :: proc(editor: ^Editor, chosen: Workspace, samples: ^Samples) {
	paths := odin_files_in(editor.directory, editor.document)
	paths = paths[:min(len(paths), SWITCHED_FILES)]
	originals := make([]string, len(paths))
	for path, i in paths {
		full, _ := os.join_path({editor.directory, path}, context.temp_allocator)
		data, _ := os.read_entire_file(full, context.allocator)
		originals[i] = string(data)
	}
	begin_modifying(editor)
	defer end_modifying(editor)
	defer for path, i in paths {
		full, _ := os.join_path({editor.directory, path}, context.temp_allocator)
		restore(editor, full, originals[i])
	}
	start_server(editor)
	defer stop_server(editor)
	open_document(editor, chosen.edits.completion[0])
	wait_for_index(editor)
	for run in 0 ..< SWITCH_RUNS {
		if editor.failure != "" {
			return
		}
		word := fmt.tprintf("switched_%d_%d", os.get_pid(), run)
		trace.reset_counts()
		for path, i in paths {
			full, _ := os.join_path({editor.directory, path}, context.temp_allocator)
			_ = os.write_entire_file(full, fmt.tprintf("%s\n%s :: %d\n", originals[i], word, i))
		}
		started := time.tick_now()
		tell_changed(editor, paths, .Changed)
		wait_for_mentions(editor, word, len(paths))
		record(samples, started, time.tick_now())
		take_counts(samples)
		testkit.forget_messages(editor.client)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
odin_files_in :: proc(directory, skipped: string) -> []string {
	found := make([dynamic]string)
	walker := os.walker_create(directory)
	defer os.walker_destroy(&walker)
	for info in os.walker_walk(&walker) {
		if info.type != .Regular || !strings.has_suffix(info.name, ".odin") {
			continue
		}
		relative := strings.trim_left(strings.trim_prefix(info.fullpath, directory), "/\\")
		if relative != skipped {
			append(&found, strings.clone(relative))
		}
	}
	slice.sort(found[:])
	return found[:]
}
