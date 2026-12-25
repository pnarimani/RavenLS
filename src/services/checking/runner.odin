package checking

import "../../cancellation"
import "../../machine"
import "../../snapshot"
import "../../syntax"
import "../../text"
import "../../threads"
import "../../workspace"
import "base:runtime"
import format "core:odin/tool-format"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

@(private)
LIMITS :: Process_Limits{2 * time.Minute, 64 << 20}
@(private = "file")
HELP_LIMITS :: Process_Limits{20 * time.Second, 4 << 20}

@(private = "file")
PREPARATION_TIME :: 3 * time.Millisecond

@(private)
Runner :: struct {
	checking:           ^Checking,
	graph:              Graph,
	overlay:            Overlay,
	compiler:           Compiler,
	uses_overlay:       bool,
	shown_failures:     bit_set[Failure],
	shown_for_profiles: bit_set[Failure],
}

@(private)
Compiler :: struct {
	path:      string,
	stamp:     workspace.Stamp,
	abilities: Abilities,
}

@(private)
Progress :: enum {
	Done,
	Interrupted,
	Failed,
}

@(private)
run_requests :: proc(checking: ^Checking) {
	context.allocator = checking.host.allocator
	runner := new(Runner)
	defer free(runner)
	runner.checking = checking
	runner.uses_overlay = true
	init_graph(&runner.graph)
	defer destroy_graph(&runner.graph)
	remove_leftovers()
	init_overlay(&runner.overlay)
	defer destroy_overlay(&runner.overlay)
	defer delete(runner.compiler.path)

	for {
		request := take_request(checking) or_break
		if run_request(runner, request) == .Failed {
			post_event(checking, {kind = .Settled, newest_seen = newest_open_file(request.view)})
		}
		destroy_request(request)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
take_request :: proc(checking: ^Checking) -> (request: Request, ok: bool) {
	threads.set_urgency(.Interactive)
	defer threads.set_urgency(.Requested)
	sync.guard(&checking.mutex)
	for {
		if checking.is_stopping {
			return
		}
		if checking.request.view == nil {
			sync.wait(&checking.request_arrived, &checking.mutex)
			continue
		}
		remaining := time.tick_diff(time.tick_now(), checking.request.due) - PREPARATION_TIME
		if remaining <= 0 {
			break
		}
		sync.wait_with_timeout(&checking.request_arrived, &checking.mutex, remaining)
	}
	request = checking.request
	checking.request = {
		paths = make(map[string]bool, checking.host.allocator),
	}
	checking.interrupt = {}
	checking.has_news = {}
	for &slot in checking.slots {
		allow_process(&slot)
	}
	allow_process(&checking.elsewhere_slot)
	return request, true
}

@(private = "file")
run_request :: proc(runner: ^Runner, request: Request) -> Progress {
	checking := runner.checking
	view := request.view
	if request.has_changed_settings {
		post_event(checking, {kind = .Forgotten})
		adopt_settings(runner, view)
	}
	failure := find_compiler(runner, view)
	uses_overlay := prepare_overlay(runner, view)
	paths := make(map[string]bool, context.temp_allocator)
	for path, is_edited in request.paths {
		paths[path] = is_edited
	}
	if uses_overlay != runner.uses_overlay || request.has_changed_settings {
		runner.uses_overlay = uses_overlay
		for file in view.open_files {
			paths[file.path] = paths[file.path]
		}
	}
	for path, is_edited in paths {
		if !os.is_absolute_path(path) {
			continue
		}
		if update_file(&runner.graph, view, path, uses_overlay, is_edited) == .Removed {
			removed := begin_result(checking)
			post_event(checking, {kind = .Removed, path = strings.clone(path, allocator_of(removed)), result = removed})
		}
	}
	keep_interesting(runner, view)

	for {
		checks := next_checks(&runner.graph, view, runner.compiler.abilities, min(PARALLEL_CHECKS, machine.limits_now(checking.host.machine).compilers))
		if len(checks) == 0 {
			post_event(checking, {kind = .Settled, newest_seen = newest_open_file(request.view)})
			if runner.graph.is_complete {
				return check_elsewhere(runner, view)
			}
			if !complete_graph(&runner.graph, view, &checking.has_news) {
				return .Interrupted
			}
			continue
		}
		if problem, has_failed := failure.?; has_failed {
			if problem != .Missing || view.settings.odin_root != "" {
				show_failure(runner, problem)
			}
			post_event(checking, {kind = .Forgotten})
			return .Failed
		}
		if progress := run_checks(runner, view, checks, request.due); progress != .Done {
			return progress
		}
	}
}

@(private = "file")
newest_open_file :: proc(view: ^snapshot.View) -> (newest: syntax.File_Id) {
	for file in view.open_files {
		newest = max(newest, file.id)
	}
	return
}

@(private = "file")
adopt_settings :: proc(runner: ^Runner, view: ^snapshot.View) {
	shown := make([dynamic]string, context.temp_allocator)
	for directory, node in runner.graph.nodes {
		if !node.is_library && node.state != .Unchecked {
			append(&shown, strings.clone(directory, context.temp_allocator))
		}
	}
	forget_graph(&runner.graph)
	for directory in shown {
		want_directory(&runner.graph, view, directory)
	}
	runner.shown_failures = {}
	runner.shown_for_profiles = {}
	runner.compiler.stamp = {}
	if ignored := ignored_flags(view.settings, context.temp_allocator); len(ignored) > 0 {
		show_failure(runner, .Ignored_Flags, strings.join(ignored, ", ", context.temp_allocator))
	}
}

@(private = "file")
find_compiler :: proc(runner: ^Runner, view: ^snapshot.View) -> Maybe(Failure) {
	path := compiler_path(view.settings)
	stamp, exists := workspace.stamp_of(path)
	if path == "" || !exists {
		runner.compiler.stamp = {}
		return .Missing
	}
	compiler := &runner.compiler
	if compiler.path != path || compiler.stamp != stamp {
		help := run_program(&runner.checking.help_slot, {command = {path, "help", "check"}, odin_root = view.settings.odin_root}, HELP_LIMITS, context.temp_allocator)
		if help.ending != .Finished {
			return .Missing if help.ending == .Not_Started else .Timed_Out
		}
		delete(compiler.path)
		compiler^ = {strings.clone(path), stamp, abilities_in(help.output)}
	}
	return nil if .Json_Errors in compiler.abilities else .Too_Old
}

@(private = "file")
compiler_path :: proc(settings: ^workspace.Settings) -> string {
	NAME :: "odin.exe" when ODIN_OS == .Windows else "odin"
	if settings.odin_root == "" {
		return ""
	}
	path, _ := os.join_path({settings.odin_root, NAME}, context.temp_allocator)
	if os.is_file(path) {
		return path
	}
	directories, _ := os.split_path_list(os.get_env("PATH", context.temp_allocator), context.temp_allocator)
	for directory in directories {
		path, _ = os.join_path({directory, NAME}, context.temp_allocator)
		if os.is_file(path) {
			return path
		}
	}
	return ""
}

@(private = "file")
prepare_overlay :: proc(runner: ^Runner, view: ^snapshot.View) -> (uses_overlay: bool) {
	unsaved := make([dynamic]^syntax.File, context.temp_allocator)
	for file in view.open_files {
		if os.is_absolute_path(file.path) && strings.has_suffix(file.path, ".odin") && !is_saved(view, file) {
			append(&unsaved, file)
		}
	}
	if .Json_Errors not_in runner.compiler.abilities {
		return true
	}
	if .Overlay not_in runner.compiler.abilities {
		if len(unsaved) > 0 {
			show_failure(runner, .No_Overlay)
		}
		return false
	}
	if _, is_written := write_overlay(&runner.overlay, unsaved[:]); !is_written {
		show_failure(runner, .No_Temporary_Directory)
		return false
	}
	return true
}

@(private = "file")
keep_interesting :: proc(runner: ^Runner, view: ^snapshot.View) {
	kept := begin_result(runner.checking)
	kept.covered = forget_uninteresting(&runner.graph, view, allocator_of(kept))
	keeps_library := false
	for directory in kept.covered {
		if node := find_node(&runner.graph, directory); node != nil && node.reports_library {
			keeps_library = true
		}
	}
	post_event(runner.checking, {kind = .Kept, result = kept, keeps_library = keeps_library})
}

@(private = "file")
Run :: struct {
	check:   Check,
	result:  Result,
	stamps:  map[string]workspace.Stamp,
	program: Program,
	slot:    ^Process_Slot,
	outcome: Outcome,
	thread:  ^threads.Thread,
}

@(private = "file")
run_checks :: proc(runner: ^Runner, view: ^snapshot.View, checks: []Check, due: time.Tick) -> (progress: Progress) {
	context.allocator = context.temp_allocator
	runs := make([]Run, len(checks))
	for check, i in checks {
		runs[i] = prepare_run(runner, view, check, &runner.checking.slots[i])
	}
	wait_until(runner.checking, due)
	for &run in runs[1:] {
		run.thread = threads.start(&run, execute_run, runtime.heap_allocator())
	}
	execute_run(&runs[0])
	for &run in runs {
		if run.thread != nil {
			threads.destroy(run.thread)
		}
		if concluded := conclude_run(runner, view, &run); progress == .Done {
			progress = concluded
		}
	}
	return
}

@(private = "file")
prepare_run :: proc(runner: ^Runner, view: ^snapshot.View, check: Check, slot: ^Process_Slot) -> (run: Run) {
	run.check = check
	run.slot = slot
	if runner.uses_overlay {
		run.check.overlay = active_overlay(&runner.overlay)
	}
	run.result = begin_result(runner.checking)
	run.result.covered = covered_directories(&runner.graph, run.check, allocator_of(run.result))
	run.result.single_file = strings.clone(check.single_file, allocator_of(run.result))
	run.stamps = stamps_of(runner, view, run.result)

	run.program = program_for(runner, view.settings, run.check)
	return
}

@(private)
program_for :: proc(runner: ^Runner, settings: ^workspace.Settings, check: Check) -> Program {
	return {
		command = command_for(runner.compiler.path, settings, runner.compiler.abilities, check),
		directory = settings.roots[0] if len(settings.roots) > 0 else "",
		odin_root = settings.odin_root,
	}
}

@(private = "file")
execute_run :: proc(run: ^Run) {
	run.outcome = run_program(run.slot, run.program, LIMITS, runtime.heap_allocator())
}

@(private = "file")
conclude_run :: proc(runner: ^Runner, view: ^snapshot.View, run: ^Run) -> Progress {
	check := run.check
	checking := runner.checking
	result := run.result
	is_posted := false
	defer {
		delete(run.outcome.output, runtime.heap_allocator())
		if !is_posted {
			destroy_event(checking, {result = result})
		}
	}
	if run.outcome.ending == .Cancelled {
		return .Interrupted
	}
	report, failure, detail := judge(run.outcome)
	if problem, has_failed := failure.?; has_failed {
		show_failure(runner, problem, detail)
		if problem == .Missing || problem == .Rejected {
			post_event(checking, {kind = .Forgotten})
		}
		return .Failed
	}

	if separate_programs(&runner.graph, view, check, package_conflicts(report)) {
		return .Done
	}

	broken := make([dynamic]string)
	outdated := collect_problems(runner, view, &result, report, run.stamps, &broken)
	if len(outdated) > 0 {
		for path in outdated {
			update_file(&runner.graph, view, path, runner.uses_overlay)
		}
		return .Done
	}
	result.replaces_library = settle_library(runner, check, result)
	finish_check(&runner.graph, check, broken[:] if result.is_syntax_only else nil)
	if result.is_syntax_only {
		result.covered = settled_directories(check, allocator_of(result))
	}
	if len(report.errors) < max_errors(view.settings) {
		result.accepted = accepted_texts(runner, view, result, broken[:], allocator_of(result))
	}
	post_event(checking, {kind = .Checked, result = result})
	is_posted = true
	return .Done
}

@(private = "file")
wait_until :: proc(checking: ^Checking, due: time.Tick) {
	if time.tick_diff(time.tick_now(), due) <= 0 {
		return
	}
	threads.set_urgency(.Interactive)
	defer threads.set_urgency(.Requested)
	sync.guard(&checking.mutex)
	for !cancellation.is_cancelled(&checking.interrupt) {
		remaining := time.tick_diff(time.tick_now(), due)
		if remaining <= 0 {
			return
		}
		sync.wait_with_timeout(&checking.request_arrived, &checking.mutex, remaining)
	}
}

@(private)
judge :: proc(outcome: Outcome) -> (report: format.Diagnostics, failure: Maybe(Failure), detail: string) {
	switch outcome.ending {
	case .Not_Started:
		return {}, .Missing, ""
	case .Timed_Out:
		return {}, .Timed_Out, ""
	case .Flooded:
		return {}, .Flooded, ""
	case .Finished, .Cancelled:
	}
	if outcome.signal != 0 {
		return {}, .Crashed, ""
	}
	is_readable: bool
	report, is_readable = read_report(outcome.output)
	looks_like_report := strings.contains(outcome.output, "{\n")
	switch {
	case !is_readable && looks_like_report, is_readable && len(report.errors) == 0 && outcome.exit_code != 0:
		return {}, .Unreadable, outcome.output
	case !is_readable && outcome.exit_code != 0:
		return {}, .Rejected, outcome.output
	case !is_readable:
		return {}, nil, ""
	}
	for reported in report.errors {
		if reported.pos.file == "" && reported.type != "warning" && len(reported.msgs) > 0 {
			return {}, .Rejected, strings.trim_prefix(reported.msgs[0], "Error: ")
		}
	}
	return report, nil, ""
}

@(private = "file")
Sources_Seen :: struct {
	runner: ^Runner,
	view:   ^snapshot.View,
	files:  map[string]^syntax.File,
}

@(private = "file")
file_seen :: proc(seen: ^Sources_Seen, path: string) -> ^syntax.File {
	if file, is_known := seen.files[path]; is_known {
		return file
	}
	file: ^syntax.File
	canonical := workspace.canonical_path(path, context.temp_allocator)
	if seen.runner.uses_overlay {
		if open_file := snapshot.find_open_file(seen.view, canonical); open_file != nil {
			file = syntax.retain(open_file)
		}
	}
	if file == nil {
		file = workspace.load_source(seen.view.sources, canonical)
	}
	seen.files[path] = file
	return file
}

@(private)
collect_problems :: proc(runner: ^Runner, view: ^snapshot.View, result: ^Result, report: format.Diagnostics, stamps: map[string]workspace.Stamp, broken: ^[dynamic]string) -> (outdated: []string) {
	context.allocator = context.temp_allocator
	allocator := allocator_of(result^)
	seen := Sources_Seen{runner, view, make(map[string]^syntax.File)}
	defer for _, file in seen.files {
		if file != nil {
			syntax.release(file)
		}
	}

	result.is_syntax_only = is_syntax_only(report)
	changed := make([dynamic]string)
	grouped := make(map[^syntax.File][dynamic]Problem)
	order := make([dynamic]^syntax.File)
	lookup := Code_Lookup{&seen, proc(data: rawptr, path: string) -> (code: string, ok: bool) {
		file := file_seen((^Sources_Seen)(data), path)
		return file.text if file != nil else "", file != nil
	}}
	for reported in report.errors {
		if reported.pos.file == "" {
			continue
		}
		file := file_seen(&seen, reported.pos.file)
		if file == nil {
			continue
		}
		if stamp, is_tracked := stamps[file.path]; is_tracked {
			if now, _ := workspace.stamp_of(file.path); now != stamp && !slice.contains(changed[:], file.path) {
				append(&changed, file.path)
			}
		}
		is_foreign := is_library(view.settings, os.dir(file.path))
		if is_foreign && reported.type == "warning" {
			continue
		}
		if file not_in grouped {
			grouped[file] = make([dynamic]Problem, allocator)
			append(&order, file)
		}
		problem := problem_from(reported, file.text, lookup, allocator)
		locate_related(&seen, &problem, runner.checking.host.client.encoding, allocator)
		append(&grouped[file], problem)
		if problem.is_syntax && (len(broken) == 0 || broken[len(broken) - 1] != file.path) {
			append(broken, file.path)
		}
	}
	if len(changed) > 0 {
		return changed[:]
	}
	for repeated in repeated_missing_imports(&seen, result.covered, report) {
		if repeated.file not_in grouped {
			grouped[repeated.file] = make([dynamic]Problem, allocator)
			append(&order, repeated.file)
		}
		problem := repeated.problem
		problem.message = strings.clone(problem.message, allocator)
		append(&grouped[repeated.file], problem)
		if !slice.contains(broken[:], repeated.file.path) {
			append(broken, repeated.file.path)
		}
	}

	files := make([]File_Result, len(order), allocator)
	for file, i in order {
		files[i] = {syntax.retain(file), is_library(view.settings, os.dir(file.path)), grouped[file][:]}
	}
	result.files = files
	return nil
}

@(private = "file")
Missing_Import :: struct {
	file:    ^syntax.File,
	problem: Problem,
}

@(private = "file")
repeated_missing_imports :: proc(seen: ^Sources_Seen, covered: []string, report: format.Diagnostics) -> []Missing_Import {
	MISSING :: SYNTAX_PREFIX + "Path does not exist: "
	Place :: struct {
		file:      ^syntax.File,
		directory: string,
	}
	settings := seen.view.settings
	missing := make(map[string]bool)
	reported_places := make(map[Place]bool)
	for reported in report.errors {
		if reported.pos.file == "" || len(reported.msgs) == 0 || !strings.has_prefix(reported.msgs[0], MISSING) {
			continue
		}
		file := file_seen(seen, reported.pos.file)
		if file == nil {
			continue
		}
		path := strings.trim_space(reported.msgs[0][len(MISSING):])
		directory := workspace.resolve_import(settings, os.dir(file.path), path, context.temp_allocator) or_continue
		missing[directory] = true
		reported_places[{file, directory}] = true
	}

	found := make([dynamic]Missing_Import)
	if len(missing) == 0 {
		return nil
	}
	for directory in covered {
		node := find_node(&seen.runner.graph, directory)
		if node == nil || node.is_library {
			continue
		}
		for recorded in node.files {
			if !recorded.is_buildable || !imports_any(recorded, missing) {
				continue
			}
			file := file_seen(seen, recorded.path)
			if file == nil {
				continue
			}
			for imported in syntax.list_imports(file, context.temp_allocator) {
				target := workspace.resolve_import(settings, directory, imported.path, context.temp_allocator) or_continue
				place := Place{file, target}
				if target not_in missing || place in reported_places {
					continue
				}
				reported_places[place] = true
				start, end := range_at(file.text, imported.declaration.pos.offset)
				message := strings.concatenate({MISSING[len(SYNTAX_PREFIX):], imported.path})
				append(&found, Missing_Import{file, {start = start, end = end, severity = .Error, is_syntax = true, message = message}})
			}
		}
	}
	return found[:]
}

@(private = "file")
imports_any :: proc(file: Code_File, directories: map[string]bool) -> bool {
	for imported in file.imports {
		if imported.directory in directories {
			return true
		}
	}
	return false
}

@(private = "file")
locate_related :: proc(seen: ^Sources_Seen, problem: ^Problem, encoding: text.Encoding, allocator := context.allocator) {
	for &related in problem.related {
		file := file_seen(seen, related.path)
		related.path = strings.clone(file.path, allocator)
		related.version = file.id
		related.location = {strings.clone(file.uri, allocator), text.range_at(file.text, file.lines, related.start, related.end, encoding)}
	}
}

@(private = "file")
is_syntax_only :: proc(report: format.Diagnostics) -> bool {
	has_syntax_error := false
	for reported in report.errors {
		if reported.pos.file == "" || len(reported.msgs) == 0 {
			continue
		}
		if !strings.has_prefix(reported.msgs[0], SYNTAX_PREFIX) {
			return false
		}
		has_syntax_error = true
	}
	return has_syntax_error
}

@(private)
stamps_of :: proc(runner: ^Runner, view: ^snapshot.View, result: Result) -> map[string]workspace.Stamp {
	stamps := make(map[string]workspace.Stamp, context.temp_allocator)
	for directory in result.covered {
		for file in find_node(&runner.graph, directory).files {
			if !runner.uses_overlay || snapshot.find_open_file(view, file.path) == nil {
				stamps[file.path], _ = workspace.stamp_of(file.path)
			}
		}
	}
	return stamps
}

@(private = "file")
settled_directories :: proc(check: Check, allocator := context.allocator) -> []string {
	settled := make([dynamic]string, allocator)
	for node in check.nodes {
		if check.single_file == "" && node.state == .Checked {
			append(&settled, strings.clone(node.directory, allocator))
		}
	}
	return settled[:]
}

@(private = "file")
accepted_texts :: proc(runner: ^Runner, view: ^snapshot.View, result: Result, broken: []string, allocator := context.allocator) -> []u64 {
	accepted := make([dynamic]u64, allocator)
	for file in view.open_files {
		directory := os.dir(file.path)
		if file.path != result.single_file && !slice.contains(result.covered, directory) || slice.contains(broken, file.path) {
			continue
		}
		node := find_node(&runner.graph, directory)
		if result.is_syntax_only && !has_broken_file(node, broken) {
			continue
		}
		record := find_file(node, file.path)
		if record != nil && record.is_included && (runner.uses_overlay || is_saved(view, file)) {
			append(&accepted, fingerprint_of(file.text))
		}
	}
	return accepted[:]
}

@(private = "file")
settle_library :: proc(runner: ^Runner, check: Check, result: Result) -> (replaces_library: bool) {
	has_library_problems := slice.any_of_proc(result.files, proc(file: File_Result) -> bool {
		return file.is_library
	})
	replaces_library = true
	for _, node in runner.graph.nodes {
		if node.reports_library && !slice.contains(check.nodes, node) {
			replaces_library = false
		}
	}
	for node in check.nodes {
		node.reports_library = has_library_problems
	}
	return
}
