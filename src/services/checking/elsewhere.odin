package checking

import "../../cancellation"
import "../../compiler"
import "../../files"
import "../../snapshot"
import "../../syntax"
import "../../trace"
import "../../workspace"
import "base:runtime"
import "core:fmt"
import "core:hash/xxhash"
import "core:os"
import "core:slice"
import "core:strings"

@(private = "file")
MAX_PACKAGES_PER_PROFILE :: 8

@(private = "file")
Found :: struct {
	files:    [dynamic]^syntax.File,
	problems: map[string][dynamic]compiler.Problem,
}

@(private)
Cached :: struct {
	key:    u64,
	result: Result,
}

@(private = "file")
Job :: struct {
	id:    string,
	view:  ^snapshot.View,
	check: compiler.Check,
}

@(private)
check_elsewhere :: proc(runner: ^Runner, view: ^snapshot.View) -> Progress {
	trace.zone("checking: check other profiles")
	settings := view.settings
	if settings.project_count <= 1 {
		return .Done
	}
	context.allocator = context.temp_allocator
	others := make([dynamic]^snapshot.View)
	defer for other in others {
		snapshot.release(other)
	}
	jobs := make([dynamic]Job)
	for i in 0 ..< settings.project_count {
		if i == settings.configuration_index || workspace.is_same_build(settings.configuration, settings.configurations[i]) {
			continue
		}
		other := snapshot.reconfigured(view, i)
		append(&others, other)
		for check in checks_of(runner, other) {
			checked := check.single_file if check.single_file != "" else check.packages[0]
			append(&jobs, Job{fmt.aprintf("%d:%s", i, checked), other, check})
		}
	}
	keep_only_jobs(runner, jobs[:])
	is_posted := false
	for job in jobs {
		if cancellation.is_cancelled(&runner.checking.has_news) || cancellation.is_cancelled(&runner.checking.interrupt) {
			return .Interrupted
		}
		has_run, progress := run_job(runner, job)
		if progress != .Done {
			return progress
		}
		if has_run {
			post_elsewhere(runner, view, jobs[:])
			is_posted = true
		}
	}
	if !is_posted {
		post_elsewhere(runner, view, jobs[:])
	}
	return .Done
}

@(private)
forget_elsewhere :: proc(runner: ^Runner) {
	for id, cached in runner.elsewhere {
		destroy_event(runner.checking, {result = cached.result})
		delete(id, runner.checking.host.allocator)
	}
	clear(&runner.elsewhere)
}

@(private = "file")
forget_job :: proc(runner: ^Runner, id: string) {
	if kept, cached := delete_key(&runner.elsewhere, id); kept != "" {
		destroy_event(runner.checking, {result = cached.result})
		delete(kept, runner.checking.host.allocator)
	}
}

@(private = "file")
keep_only_jobs :: proc(runner: ^Runner, jobs: []Job) {
	gone := make([dynamic]string)
	next_id: for id in runner.elsewhere {
		for job in jobs {
			if job.id == id {
				continue next_id
			}
		}
		append(&gone, id)
	}
	for id in gone {
		forget_job(runner, id)
	}
}

@(private = "file")
run_job :: proc(runner: ^Runner, job: Job) -> (has_run: bool, progress: Progress) {
	trace.zone("checking: check profile", job.view.settings.profile)
	checking := runner.checking
	view := job.view
	check := job.check
	key := key_of(runner, view, check)
	if cached, is_known := runner.elsewhere[job.id]; is_known && key != 0 && cached.key == key {
		return false, .Done
	}
	if runner.uses_overlay {
		check.overlay = active_overlay(&runner.overlay)
	}
	run := compiler.Run {
		reading   = {&runner.graph, view, runner.uses_overlay, checking.host.client.encoding},
		compiler  = runner.tool,
		directory = view.settings.roots[0] if len(view.settings.roots) > 0 else "",
		slot      = &checking.elsewhere_slot,
	}
	prepared := compiler.prepare(run, check)
	own := make([]string, 1)
	own[0] = directory_checked(check)
	compiler.note_stamps(run, &prepared.stamps, snapshot.package_files(view, own[0]))
	outcome := compiler.run_program(run.slot, prepared.program, compiler.CHECK_LIMITS, runtime.heap_allocator())
	defer delete(outcome.output, runtime.heap_allocator())
	if outcome.ending == .Cancelled {
		return false, .Interrupted
	}
	result := begin_result(checking)
	report, failure, detail := compiler.judge(outcome)
	if problem, has_failed := failure.?; has_failed {
		if problem != .Rejected {
			destroy_event(checking, {result = result})
			forget_job(runner, job.id)
			return true, .Done
		}
		show_failure(runner, problem, fmt.aprintf("(%s profile) %s", view.settings.profile, detail), is_of_a_profile = true)
	} else {
		collected := compiler.collect_problems(run.reading, own, report, prepared.stamps, allocator_of(result))
		if len(collected.outdated) > 0 {
			destroy_event(checking, {result = result})
			return false, .Interrupted
		}
		result.files = collected.files
	}
	forget_job(runner, job.id)
	runner.elsewhere[strings.clone(job.id, checking.host.allocator)] = {key, result}
	return true, .Done
}

@(private = "file")
directory_checked :: proc(check: compiler.Check) -> string {
	return os.dir(check.single_file) if check.single_file != "" else check.packages[0]
}

@(private = "file")
key_of :: proc(runner: ^Runner, view: ^snapshot.View, check: compiler.Check) -> u64 {
	if !runner.uses_overlay {
		return 0
	}
	key := strings.builder_make()
	fmt.sbprint(&key, runner.tool.stamp)
	for part in compiler.command_for(runner.tool.path, view.settings, runner.tool.abilities, check) {
		strings.write_string(&key, part)
		strings.write_byte(&key, 0)
	}
	for directory in compiler.reached_directories(&runner.graph, check) {
		if workspace.is_library(view.settings, directory) && workspace.is_inside(directory, view.settings.odin_root) {
			continue
		}
		for path in snapshot.package_files(view, directory) {
			note_content(&key, view, path)
		}
	}
	if check.single_file != "" {
		note_content(&key, view, check.single_file)
	}
	for file in view.open_files {
		if workspace.is_library(view.settings, os.dir(file.path)) {
			note_content(&key, view, file.path)
		}
	}
	return xxhash.XXH3_64(key.buf[:])
}

@(private = "file")
note_content :: proc(key: ^strings.Builder, view: ^snapshot.View, path: string) {
	if open := snapshot.find_open_file(view, path); open != nil {
		fmt.sbprintf(key, "%s open %d\n", path, open.id)
	} else {
		fmt.sbprintf(key, "%s %d\n", path, files.content_of(view.root, path))
	}
}

@(private = "file")
post_elsewhere :: proc(runner: ^Runner, view: ^snapshot.View, jobs: []Job) {
	combined := begin_result(runner.checking)
	allocator := allocator_of(combined)
	newest := make(map[string]^syntax.File)
	for job in jobs {
		cached := runner.elsewhere[job.id] or_continue
		for reported in cached.result.files {
			if known := newest[reported.file.path]; known == nil || known.id < reported.file.id {
				newest[reported.file.path] = reported.file
			}
		}
	}
	found := Found{make([dynamic]^syntax.File), make(map[string][dynamic]compiler.Problem)}
	for job in jobs {
		cached := runner.elsewhere[job.id] or_continue
		for reported in cached.result.files {
			merge(&found, newest[reported.file.path], reported, job.view.settings.profile, allocator)
		}
	}
	reported := make([]compiler.File_Problems, len(found.files), allocator)
	for file, i in found.files {
		reported[i] = {file, workspace.is_library(view.settings, os.dir(file.path)), found.problems[file.path][:]}
	}
	combined.files = reported
	post_event(runner.checking, {kind = .Checked_Elsewhere, result = combined})
}

@(private = "file")
checks_of :: proc(runner: ^Runner, view: ^snapshot.View) -> []compiler.Check {
	checks := make([dynamic]compiler.Check)
	target := view.settings.target
	for file in view.open_files {
		if len(checks) == MAX_PACKAGES_PER_PROFILE {
			break
		}
		if !os.is_absolute_path(file.path) || !strings.has_suffix(file.path, ".odin") {
			continue
		}
		directory := os.dir(file.path)
		if workspace.is_library(view.settings, directory) || !workspace.is_package_file(os.base(file.path), target) {
			continue
		}
		if !compiler.read_header(file.text, target, project = workspace.project_name_of(directory)).is_included {
			continue
		}
		node := compiler.find_node(&runner.graph, directory)
		if node == nil {
			continue
		}
		nodes := make([]^compiler.Node, 1)
		nodes[0] = node
		if node.is_script {
			append(&checks, compiler.Check{single_file = file.path, nodes = nodes})
			continue
		}
		if !is_listed(checks[:], directory) {
			packages := make([]string, 1)
			packages[0] = directory
			append(&checks, compiler.Check{packages = packages, nodes = nodes})
		}
	}
	return checks[:]
}

@(private = "file")
is_listed :: proc(checks: []compiler.Check, directory: string) -> bool {
	for check in checks {
		if len(check.packages) > 0 && check.packages[0] == directory {
			return true
		}
	}
	return false
}

@(private = "file")
merge :: proc(found: ^Found, file: ^syntax.File, reported: compiler.File_Problems, profile: string, allocator: runtime.Allocator) {
	path := file.path
	if path not_in found.problems {
		append(&found.files, syntax.retain(file))
		found.problems[path] = make([dynamic]compiler.Problem, allocator)
	}
	problems := &found.problems[path]
	moved := slice.clone_to_dynamic(reported.problems, context.temp_allocator)
	carry_over(&moved, reported.file.text, file.text)
	for problem in moved {
		known: ^compiler.Problem
		for &candidate in problems {
			if is_same_finding(candidate, problem) {
				known = &candidate
				break
			}
		}
		if known != nil {
			if !slice.contains(strings.split(known.label, ", "), profile) {
				known.label = strings.concatenate({known.label, ", ", profile}, allocator)
			}
			continue
		}
		copied := copy_problem(problem, allocator)
		copied.label = strings.clone(profile, allocator)
		append(problems, copied)
	}
}
