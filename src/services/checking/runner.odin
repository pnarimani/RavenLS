package checking

import "../../compiler"
import "../../cancellation"
import "../../snapshot"
import "../../syntax"
import "../../threads"
import "../../workspace"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

@(private = "file")
PREPARATION_TIME :: 3 * time.Millisecond

@(private)
Runner :: struct {
	checking:       ^Checking,
	graph:          compiler.Graph,
	overlay:        Overlay,
	tool:           compiler.Compiler,
	uses_overlay:   bool,
	shown_failures: bit_set[compiler.Failure],
}

@(private = "file")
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
	compiler.init_graph(&runner.graph)
	defer compiler.destroy_graph(&runner.graph)
	remove_leftovers()
	init_overlay(&runner.overlay)
	defer destroy_overlay(&runner.overlay)
	defer delete(runner.tool.path)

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
	compiler.allow_process(&checking.slot)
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
			removed := begin_result(checking)
			post_event(checking, {kind = .Removed, path = strings.clone(path, allocator_of(removed)), result = removed})
		}
	}
	keep_interesting(runner, view)

	for {
		check, has_work := compiler.next_check(&runner.graph, view, runner.tool.abilities)
		if !has_work {
			post_event(checking, {kind = .Settled, newest_seen = newest_open_file(request.view)})
			if runner.graph.is_complete {
				return .Done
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
		if progress := run_check(runner, view, check, request.due); progress != .Done {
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
	compiler.forget_graph(&runner.graph)
	for directory in shown {
		compiler.want_directory(&runner.graph, view, directory)
	}
	runner.shown_failures = {}
	runner.tool.stamp = {}
	if ignored := compiler.ignored_flags(view.settings, context.temp_allocator); len(ignored) > 0 {
		show_failure(runner, .Ignored_Flags, strings.join(ignored, ", ", context.temp_allocator))
	}
}

@(private = "file")
prepare_overlay :: proc(runner: ^Runner, view: ^snapshot.View) -> (uses_overlay: bool) {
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
run_check :: proc(runner: ^Runner, view: ^snapshot.View, check: compiler.Check, due: time.Tick) -> Progress {
	check := check
	checking := runner.checking
	context.allocator = context.temp_allocator
	if runner.uses_overlay {
		check.overlay = active_overlay(&runner.overlay)
	}
	result := begin_result(checking)
	is_posted := false
	defer if !is_posted {
		destroy_event(checking, {result = result})
	}
	result.covered = compiler.covered_directories(&runner.graph, check, allocator_of(result))
	result.single_file = strings.clone(check.single_file, allocator_of(result))
	stamps := stamps_of(runner, view, result)

	settings := view.settings
	program := compiler.Program {
		command   = compiler.command_for(runner.tool.path, settings, runner.tool.abilities, check),
		directory = settings.roots[0] if len(settings.roots) > 0 else "",
		odin_root = settings.odin_root,
	}
	wait_until(checking, due)
	outcome := compiler.run_program(&checking.slot, program, compiler.CHECK_LIMITS)
	if outcome.ending == .Cancelled {
		return .Interrupted
	}
	report, failure, detail := compiler.judge(outcome)
	if problem, has_failed := failure.?; has_failed {
		show_failure(runner, problem, detail)
		if problem == .Missing || problem == .Rejected {
			post_event(checking, {kind = .Forgotten})
		}
		return .Failed
	}

	if compiler.separate_programs(&runner.graph, view, check, compiler.package_conflicts(report)) {
		return .Done
	}

	reading := compiler.Reading{&runner.graph, view, runner.uses_overlay, checking.host.client.encoding}
	collected := compiler.collect_problems(reading, result.covered, report, stamps, allocator_of(result))
	if len(collected.outdated) > 0 {
		for path in collected.outdated {
			compiler.update_file(&runner.graph, view, path, runner.uses_overlay)
		}
		return .Done
	}
	broken := collected.broken
	result.files = collected.files
	result.is_syntax_only = collected.is_syntax_only
	result.replaces_library = settle_library(runner, check, result)
	compiler.finish_check(&runner.graph, check, broken if result.is_syntax_only else nil)
	if result.is_syntax_only {
		result.covered = settled_directories(check, allocator_of(result))
	}
	if len(report.errors) < compiler.max_errors(view.settings) {
		result.accepted = accepted_texts(runner, view, result, broken, allocator_of(result))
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

@(private = "file")
stamps_of :: proc(runner: ^Runner, view: ^snapshot.View, result: Result) -> map[string]workspace.Stamp {
	stamps := make(map[string]workspace.Stamp, context.temp_allocator)
	for directory in result.covered {
		for file in compiler.find_node(&runner.graph, directory).files {
			if !runner.uses_overlay || snapshot.find_open_file(view, file.path) == nil {
				stamps[file.path], _ = workspace.stamp_of(file.path)
			}
		}
	}
	return stamps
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
