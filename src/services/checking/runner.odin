package checking

import "../../compiler"
import "../../cancellation"
import "../../machine"
import "../../snapshot"
import "../../syntax"
import "../../threads"
import "../../trace"
import "base:runtime"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

@(private = "file")
PREPARATION_TIME :: 3 * time.Millisecond

@(private)
Runner :: struct {
	checking:           ^Checking,
	graph:              compiler.Graph,
	overlay:            Overlay,
	tool:               compiler.Compiler,
	uses_overlay:       bool,
	shown_failures:     bit_set[compiler.Failure],
	shown_for_profiles: bit_set[compiler.Failure],
	asked:              trace.Moment,
	elsewhere:          map[string]Cached,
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
	trace.name_thread("runner")
	runner := new(Runner)
	defer free(runner)
	runner.checking = checking
	runner.uses_overlay = true
	compiler.init_graph(&runner.graph)
	defer compiler.destroy_graph(&runner.graph)
	remove_leftovers()
	init_overlay(&runner.overlay)
	defer destroy_overlay(&runner.overlay)
	defer delete(runner.tool.path)
	runner.elsewhere = make(map[string]Cached)
	defer delete(runner.elsewhere)
	defer forget_elsewhere(runner)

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
			trace.zone("idle")
			sync.wait(&checking.request_arrived, &checking.mutex)
			continue
		}
		remaining := time.tick_diff(time.tick_now(), checking.request.due) - PREPARATION_TIME
		if remaining <= 0 {
			break
		}
		trace.zone("checking: pause after typing")
		sync.wait_with_timeout(&checking.request_arrived, &checking.mutex, remaining)
	}
	request = checking.request
	checking.request = {
		paths = make(map[string]bool, checking.host.allocator),
	}
	checking.interrupt = {}
	checking.has_news = {}
	for &slot in checking.slots {
		compiler.allow_process(&slot)
	}
	compiler.allow_process(&checking.elsewhere_slot)
	return request, true
}

@(private = "file")
run_request :: proc(runner: ^Runner, request: Request) -> Progress {
	trace.zone("checking: run request")
	checking := runner.checking
	view := request.view
	runner.asked = request.asked
	if request.has_changed_settings {
		post_event(checking, {kind = .Forgotten})
		forget_elsewhere(runner)
		adopt_settings(runner, view)
	}
	failure := compiler.find(&runner.tool, view.settings, &checking.help_slot)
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
		if compiler.update_file(&runner.graph, view, path, uses_overlay, is_edited) == .Removed {
			forget_constants(checking, path)
			removed := begin_result(checking)
			post_event(checking, {kind = .Removed, path = strings.clone(path, allocator_of(removed)), result = removed})
		}
	}
	keep_interesting(runner, view)

	for {
		checks := compiler.next_checks(&runner.graph, view, runner.tool.abilities, min(PARALLEL_CHECKS, machine.limits_now(checking.host.machine).compilers))
		if len(checks) == 0 {
			post_event(checking, {kind = .Settled, newest_seen = newest_open_file(request.view)})
			if runner.graph.is_complete {
				return check_elsewhere(runner, view)
			}
			if !compiler.complete_graph(&runner.graph, view, &checking.has_news) {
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
		if cancellation.is_cancelled(&checking.interrupt) || brings_new_work(runner) {
			return .Interrupted
		}
	}
}

@(private = "file")
brings_new_work :: proc(runner: ^Runner) -> bool {
	checking := runner.checking
	if !cancellation.is_cancelled(&checking.has_news) {
		return false
	}
	sync.guard(&checking.mutex)
	for path in checking.request.paths {
		if !os.is_absolute_path(path) {
			continue
		}
		if node := compiler.find_node(&runner.graph, os.dir(path)); node == nil || node.state != .Wanted || !node.is_open {
			return true
		}
	}
	return false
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
	trace.zone("checking: adopt settings")
	shown := make([dynamic]string, context.temp_allocator)
	for directory, node in runner.graph.nodes {
		if !node.is_library && node.state != .Unchecked {
			append(&shown, strings.clone(directory, context.temp_allocator))
		}
	}
	compiler.forget_graph(&runner.graph)
	for directory in shown {
		compiler.want_directory(&runner.graph, view, directory)
	}
	runner.shown_failures = {}
	runner.shown_for_profiles = {}
	runner.tool.stamp = {}
	if ignored := compiler.ignored_flags(view.settings, context.temp_allocator); len(ignored) > 0 {
		show_failure(runner, .Ignored_Flags, strings.join(ignored, ", ", context.temp_allocator))
	}
}

@(private = "file")
prepare_overlay :: proc(runner: ^Runner, view: ^snapshot.View) -> (uses_overlay: bool) {
	trace.zone("checking: prepare overlay")
	unsaved := make([dynamic]^syntax.File, context.temp_allocator)
	for file in view.open_files {
		if os.is_absolute_path(file.path) && strings.has_suffix(file.path, ".odin") && !compiler.is_saved(view, file) {
			append(&unsaved, file)
		}
	}
	if .Json_Errors not_in runner.tool.abilities {
		return true
	}
	if .Overlay not_in runner.tool.abilities {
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
	trace.zone("checking: keep interesting")
	kept := begin_result(runner.checking)
	kept.covered = compiler.forget_uninteresting(&runner.graph, view, allocator_of(kept))
	keeps_library := false
	for directory in kept.covered {
		if node := compiler.find_node(&runner.graph, directory); node != nil && node.reports_library {
			keeps_library = true
		}
	}
	post_event(runner.checking, {kind = .Kept, result = kept, keeps_library = keeps_library})
}

@(private = "file")
Started :: struct {
	checking: ^Checking,
	number:   int,
	last_run: time.Duration,
	duration: time.Duration,
	run:      compiler.Run,
	prepared: compiler.Prepared,
	result:   Result,
	outcome:  compiler.Outcome,
	thread:   ^threads.Thread,
}

@(private = "file")
run_checks :: proc(runner: ^Runner, view: ^snapshot.View, checks: []compiler.Check, due: time.Tick) -> (progress: Progress) {
	trace.zone("checking: run checks")
	trace.note("checking: checks", len(checks))
	context.allocator = context.temp_allocator
	all := make([]Started, len(checks))
	for check, i in checks {
		all[i] = prepare_check(runner, view, check, &runner.checking.slots[i])
		all[i].checking, all[i].number = runner.checking, i
		all[i].last_run = last_run_of(runner.checking, check)
	}
	wait_until(runner.checking, due)
	for &started in all[1:] {
		started.thread = threads.start(&started, run_compiler, runtime.heap_allocator())
	}
	run_compiler(&all[0])
	for &started in all {
		if started.thread != nil {
			threads.destroy(started.thread)
		}
		if concluded := conclude_check(runner, view, &started); progress == .Done {
			progress = concluded
		}
	}
	return
}

@(private = "file")
prepare_check :: proc(runner: ^Runner, view: ^snapshot.View, check: compiler.Check, slot: ^compiler.Process_Slot) -> (started: Started) {
	trace.zone("checking: prepare check")
	check := check
	if runner.uses_overlay {
		check.overlay = active_overlay(&runner.overlay)
	}
	settings := view.settings
	started.run = {
		reading   = {&runner.graph, view, runner.uses_overlay, runner.checking.host.client.encoding},
		compiler  = runner.tool,
		directory = settings.roots[0] if len(settings.roots) > 0 else "",
		slot      = slot,
	}
	started.result = begin_result(runner.checking)
	started.prepared = compiler.prepare(started.run, check, allocator_of(started.result))
	started.result.covered = started.prepared.covered
	started.result.single_file = strings.clone(check.single_file, allocator_of(started.result))
	return
}

@(private = "file")
run_compiler :: proc(started: ^Started) {
	trace.name_thread("compiler")
	trace.zone("checking: run compiler")
	began := time.tick_now()
	if started.last_run > 0 {
		spare_within(started.checking, started.number, {time.tick_add(began, started.last_run / 2), time.tick_add(began, 2 * started.last_run)})
	}
	started.outcome = compiler.run_program(started.run.slot, started.prepared.program, compiler.CHECK_LIMITS, runtime.heap_allocator())
	started.duration = time.tick_since(began)
	spare_within(started.checking, started.number, {})
}

@(private = "file")
spare_within :: proc(checking: ^Checking, number: int, window: Window) {
	sync.guard(&checking.mutex)
	checking.spared[number] = window
}

@(private = "file")
directories_of :: proc(check: compiler.Check) -> []string {
	if check.single_file == "" {
		return check.packages
	}
	directories := make([]string, 1, context.temp_allocator)
	directories[0] = os.dir(check.single_file)
	return directories
}

@(private = "file")
last_run_of :: proc(checking: ^Checking, check: compiler.Check) -> (longest: time.Duration) {
	sync.guard(&checking.mutex)
	for directory in directories_of(check) {
		longest = max(longest, checking.durations[directory])
	}
	return
}

@(private = "file")
note_duration :: proc(checking: ^Checking, check: compiler.Check, duration: time.Duration) {
	sync.guard(&checking.mutex)
	for directory in directories_of(check) {
		if directory in checking.durations {
			checking.durations[directory] = duration
		} else {
			checking.durations[strings.clone(directory, checking.host.allocator)] = duration
		}
	}
}

@(private = "file")
conclude_check :: proc(runner: ^Runner, view: ^snapshot.View, started: ^Started) -> Progress {
	trace.zone("checking: conclude check")
	check := started.prepared.check
	checking := runner.checking
	settings := view.settings
	result := started.result
	is_posted := false
	defer {
		delete(started.outcome.output, runtime.heap_allocator())
		if !is_posted {
			destroy_event(checking, {result = result})
		}
	}
	performed := compiler.conclude(started.run, started.prepared, started.outcome, allocator_of(result))
	if (performed.verdict == .Checked || performed.verdict == .Outdated) && !performed.is_syntax_only {
		note_duration(runner.checking, check, started.duration)
	}
	switch performed.verdict {
	case .Cancelled:
		return .Interrupted
	case .Failed:
		show_failure(runner, performed.failure, performed.detail)
		if performed.failure == .Missing || performed.failure == .Rejected {
			post_event(checking, {kind = .Forgotten})
		}
		return .Failed
	case .Outdated:
		for path in performed.outdated {
			compiler.update_file(&runner.graph, view, path, runner.uses_overlay)
		}
		return .Done
	case .Separated:
		return .Done
	case .Checked:
	}

	result.files = performed.files
	result.is_syntax_only = performed.is_syntax_only
	result.replaces_library = settle_library(runner, check, result)
	if result.is_syntax_only {
		result.covered = settled_directories(check, allocator_of(result))
	}
	if !compiler.may_be_cut_short(settings, performed.error_count) {
		result.accepted = accepted_texts(runner, view, result, performed.broken, allocator_of(result))
	}
	post_event(checking, {kind = .Checked, result = result, asked = runner.asked})
	is_posted = true
	return .Done
}

@(private = "file")
wait_until :: proc(checking: ^Checking, due: time.Tick) {
	if time.tick_diff(time.tick_now(), due) <= 0 {
		return
	}
	trace.zone("checking: wait until due")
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

@(private = "file")
settled_directories :: proc(check: compiler.Check, allocator := context.allocator) -> []string {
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
		node := compiler.find_node(&runner.graph, directory)
		if result.is_syntax_only && !compiler.has_broken_file(node, broken) {
			continue
		}
		record := compiler.find_file(node, file.path)
		if record != nil && record.is_included && (runner.uses_overlay || compiler.is_saved(view, file)) {
			append(&accepted, compiler.fingerprint_of(file.text))
		}
	}
	return accepted[:]
}

@(private = "file")
settle_library :: proc(runner: ^Runner, check: compiler.Check, result: Result) -> (replaces_library: bool) {
	has_library_problems := slice.any_of_proc(result.files, proc(file: compiler.File_Problems) -> bool {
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
