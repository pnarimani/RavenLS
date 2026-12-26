package checking

import "../../cancellation"
import "../../compiler"
import "../../snapshot"
import "../../syntax"
import "../../trace"
import "../../workspace"
import "base:runtime"
import "core:fmt"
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
check_elsewhere :: proc(runner: ^Runner, view: ^snapshot.View) -> Progress {
	trace.zone("checking: check other profiles")
	settings := view.settings
	if settings.project_count <= 1 {
		return .Done
	}
	context.allocator = context.temp_allocator
	combined := begin_result(runner.checking)
	found := Found{make([dynamic]^syntax.File), make(map[string][dynamic]compiler.Problem)}
	is_posted := false
	defer if !is_posted {
		for file in found.files {
			syntax.release(file)
		}
		destroy_event(runner.checking, {result = combined})
	}
	for i in 0 ..< settings.project_count {
		if i == settings.configuration_index || workspace.is_same_build(settings.configuration, settings.configurations[i]) {
			continue
		}
		other := snapshot.reconfigured(view, i)
		defer snapshot.release(other)
		if progress := check_profile(runner, other, &found, allocator_of(combined)); progress != .Done {
			return progress
		}
	}
	files := make([]compiler.File_Problems, len(found.files), allocator_of(combined))
	for file, i in found.files {
		files[i] = {file, workspace.is_library(settings, os.dir(file.path)), found.problems[file.path][:]}
	}
	combined.files = files
	post_event(runner.checking, {kind = .Checked_Elsewhere, result = combined})
	is_posted = true
	return .Done
}

@(private = "file")
check_profile :: proc(runner: ^Runner, view: ^snapshot.View, found: ^Found, allocator: runtime.Allocator) -> Progress {
	trace.zone("checking: check profile", view.settings.profile)
	checking := runner.checking
	for check in checks_of(runner, view) {
		if cancellation.is_cancelled(&checking.has_news) || cancellation.is_cancelled(&checking.interrupt) {
			return .Interrupted
		}
		result := begin_result(checking)
		defer destroy_event(checking, {result = result})
		covered := make([]string, 1, allocator_of(result))
		covered[0] = strings.clone(os.dir(check.single_file) if check.single_file != "" else check.packages[0], allocator_of(result))
		result.covered = covered
		stamps := stamps_of(runner, view, covered[0])

		check := check
		if runner.uses_overlay {
			check.overlay = active_overlay(&runner.overlay)
		}
		settings := view.settings
		program := compiler.Program {
			command   = compiler.command_for(runner.tool.path, settings, runner.tool.abilities, check),
			directory = settings.roots[0] if len(settings.roots) > 0 else "",
			odin_root = settings.odin_root,
		}
		outcome := compiler.run_program(&checking.elsewhere_slot, program, compiler.CHECK_LIMITS, runtime.heap_allocator())
		defer delete(outcome.output, runtime.heap_allocator())
		if outcome.ending == .Cancelled {
			return .Interrupted
		}
		report, failure, detail := compiler.judge(outcome)
		if problem, has_failed := failure.?; has_failed {
			if problem == .Rejected {
				show_failure(runner, problem, fmt.aprintf("(%s profile) %s", view.settings.profile, detail), is_of_a_profile = true)
			}
			continue
		}
		reading := compiler.Reading{&runner.graph, view, runner.uses_overlay, checking.host.client.encoding}
		collected := compiler.collect_problems(reading, covered, report, stamps, allocator_of(result))
		if len(collected.outdated) > 0 {
			return .Interrupted
		}
		result.files = collected.files
		for reported in result.files {
			merge(found, reported, view.settings.profile, allocator)
		}
	}
	return .Done
}

@(private = "file")
stamps_of :: proc(runner: ^Runner, view: ^snapshot.View, directory: string) -> map[string]workspace.Stamp {
	stamps := make(map[string]workspace.Stamp, context.temp_allocator)
	for file in compiler.find_node(&runner.graph, directory).files {
		if !runner.uses_overlay || snapshot.find_open_file(view, file.path) == nil {
			stamps[file.path], _ = workspace.stamp_of(file.path)
		}
	}
	return stamps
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
		if node := compiler.find_node(&runner.graph, directory); node != nil && node.is_script {
			append(&checks, compiler.Check{single_file = file.path})
			continue
		}
		if !is_listed(checks[:], directory) {
			packages := make([]string, 1)
			packages[0] = directory
			append(&checks, compiler.Check{packages = packages})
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
merge :: proc(found: ^Found, reported: compiler.File_Problems, profile: string, allocator: runtime.Allocator) {
	path := reported.file.path
	if path not_in found.problems {
		append(&found.files, syntax.retain(reported.file))
		found.problems[path] = make([dynamic]compiler.Problem, allocator)
	}
	problems := &found.problems[path]
	for problem in reported.problems {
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
