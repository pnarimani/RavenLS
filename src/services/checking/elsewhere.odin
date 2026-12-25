package checking

import "../../cancellation"
import "../../snapshot"
import "../../syntax"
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
	problems: map[string][dynamic]Problem,
}

@(private)
check_elsewhere :: proc(runner: ^Runner, view: ^snapshot.View) -> Progress {
	settings := view.settings
	if settings.project_count <= 1 {
		return .Done
	}
	context.allocator = context.temp_allocator
	combined := begin_result(runner.checking)
	found := Found{make([dynamic]^syntax.File), make(map[string][dynamic]Problem)}
	is_posted := false
	defer if !is_posted {
		for file in found.files {
			syntax.release(file)
		}
		destroy_event(runner.checking, {result = combined})
	}
	for i in 0 ..< settings.project_count {
		if i == settings.configuration_index || is_same_build(settings, &settings.configurations[i]) {
			continue
		}
		other := snapshot.reconfigured(view, i)
		defer snapshot.release(other)
		if progress := check_profile(runner, other, &found, allocator_of(combined)); progress != .Done {
			return progress
		}
	}
	files := make([]File_Result, len(found.files), allocator_of(combined))
	for file, i in found.files {
		files[i] = {file, is_library(settings, os.dir(file.path)), found.problems[file.path][:]}
	}
	combined.files = files
	post_event(runner.checking, {kind = .Checked_Elsewhere, result = combined})
	is_posted = true
	return .Done
}

@(private = "file")
is_same_build :: proc(active: ^workspace.Settings, other: ^workspace.Configuration) -> bool {
	return other.target.name == active.target.name && slice.equal(other.defines, active.defines) && slice.equal(other.check_flags, active.check_flags)
}

@(private = "file")
check_profile :: proc(runner: ^Runner, view: ^snapshot.View, found: ^Found, allocator: runtime.Allocator) -> Progress {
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
		stamps := stamps_of(runner, view, result)

		check := check
		if runner.uses_overlay {
			check.overlay = active_overlay(&runner.overlay)
		}
		outcome := run_program(&checking.elsewhere_slot, program_for(runner, view.settings, check), LIMITS, runtime.heap_allocator())
		defer delete(outcome.output, runtime.heap_allocator())
		if outcome.ending == .Cancelled {
			return .Interrupted
		}
		report, failure, detail := judge(outcome)
		if problem, has_failed := failure.?; has_failed {
			if problem == .Rejected {
				show_failure(runner, problem, fmt.aprintf("(%s profile) %s", view.settings.profile, detail), is_of_a_profile = true)
			}
			continue
		}
		broken := make([dynamic]string)
		if len(collect_problems(runner, view, &result, report, stamps, &broken)) > 0 {
			return .Interrupted
		}
		for reported in result.files {
			merge(found, reported, view.settings.profile, allocator)
		}
	}
	return .Done
}

@(private = "file")
checks_of :: proc(runner: ^Runner, view: ^snapshot.View) -> []Check {
	checks := make([dynamic]Check)
	target := view.settings.target
	for file in view.open_files {
		if len(checks) == MAX_PACKAGES_PER_PROFILE {
			break
		}
		if !os.is_absolute_path(file.path) || !strings.has_suffix(file.path, ".odin") {
			continue
		}
		directory := os.dir(file.path)
		if is_library(view.settings, directory) || !workspace.is_package_file(os.base(file.path), target) {
			continue
		}
		if !read_header(file.text, target, project = workspace.project_name_of(directory)).is_included {
			continue
		}
		if node := find_node(&runner.graph, directory); node != nil && node.is_script {
			append(&checks, Check{single_file = file.path})
			continue
		}
		if !is_listed(checks[:], directory) {
			packages := make([]string, 1)
			packages[0] = directory
			append(&checks, Check{packages = packages})
		}
	}
	return checks[:]
}

@(private = "file")
is_listed :: proc(checks: []Check, directory: string) -> bool {
	for check in checks {
		if len(check.packages) > 0 && check.packages[0] == directory {
			return true
		}
	}
	return false
}

@(private = "file")
merge :: proc(found: ^Found, reported: File_Result, profile: string, allocator: runtime.Allocator) {
	path := reported.file.path
	if path not_in found.problems {
		append(&found.files, syntax.retain(reported.file))
		found.problems[path] = make([dynamic]Problem, allocator)
	}
	problems := &found.problems[path]
	for problem in reported.problems {
		known: ^Problem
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
