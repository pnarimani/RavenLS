package check

import "../compiler"
import "../syntax"
import "../workspace"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

@(private)
compile :: proc(job: ^Job) {
	context.allocator = job.heap
	slot := &job.interruption.slot
	tool: compiler.Compiler
	defer delete(tool.path)
	failure := compiler.find(&tool, job.settings, slot)
	graph: compiler.Graph
	compiler.init_graph(&graph)
	defer compiler.destroy_graph(&graph)
	graph.checks_closed_programs = true
	for pkg in job.packages {
		compiler.want_directory(&graph, job.view, pkg.directory)
	}
	compiler.want_importing(&graph, job.view, directories_of(job.packages), directories_of(job.surroundings))
	leave_out_unselected_programs(job, &graph)
	defer note_unreadable(job, &graph)

	if problem, has_failed := failure.?; has_failed {
		job.failure = failure_text(job, problem)
		return
	}
	if ignored := compiler.ignored_flags(job.settings, context.temp_allocator); len(ignored) > 0 {
		add_note(job, &job.compiled.notes, fmt.tprintf("These check_flags in %s do not work here and are ignored: %s", workspace.CONFIG_NAME, strings.join(ignored, ", ", context.temp_allocator)))
	}
	run := compiler.Run {
		reading   = {&graph, job.view, false, .Utf8},
		compiler  = tool,
		directory = job.selection.project,
		slot      = slot,
	}
	for {
		check := compiler.next_check(&graph, job.view, tool.abilities) or_break
		verdict := run_check(job, run, check)
		job.is_outdated ||= verdict == .Outdated
		if verdict == .Failed || verdict == .Cancelled || verdict == .Outdated {
			return
		}
		free_all(context.temp_allocator)
	}
	note_programs(job, &graph)
	note_limit(job)
}

@(private = "file")
directories_of :: proc(packages: []workspace.Surveyed_Package) -> []string {
	directories := make([]string, len(packages), context.temp_allocator)
	for pkg, i in packages {
		directories[i] = pkg.directory
	}
	return directories
}

@(private = "file")
note_limit :: proc(job: ^Job) {
	if !job.compiled.is_cut_short {
		return
	}
	if len(job.compiled.found) == 0 {
		job.failure = strings.concatenate({"The compiler stopped after too many errors in other files, so this is incomplete. Fix them first or raise -max-error-count in ", workspace.CONFIG_NAME, "."}, job.allocator)
		return
	}
	add_note(job, &job.compiled.notes, fmt.tprintf("The compiler stops after %d errors, so there may be more.", compiler.max_errors(job.settings)))
}

@(private = "file")
note_programs :: proc(job: ^Job, graph: ^compiler.Graph) {
	context.allocator = context.temp_allocator
	for pkg in job.packages {
		node := compiler.find_node(graph, pkg.directory)
		if node == nil || !node.is_script {
			continue
		}
		entry_points := make([dynamic]string)
		is_certain, is_wanted := true, false
		for file in node.files {
			if !file.is_included {
				continue
			}
			is_wanted ||= file.path in job.selected
			is_certain &&= file.declares_main
			if file.declares_main {
				append(&entry_points, os.base(file.path))
			}
		}
		if is_certain || !is_wanted {
			continue
		}
		add_note(job, &job.compiled.notes, fmt.tprintf("The files in %s were checked one by one, because main is declared in %s. If they belong together, keep only one main.", shown_path(job, pkg.directory), list_of(entry_points[:])))
	}
}

@(private = "file")
list_of :: proc(names: []string) -> string {
	MAX_NAMES :: 3
	slice.sort(names)
	if len(names) > MAX_NAMES {
		return fmt.tprintf("%s and %d more", strings.join(names[:MAX_NAMES], ", "), len(names) - MAX_NAMES)
	}
	last := len(names) - 1
	return strings.concatenate({strings.join(names[:last], ", "), " and ", names[last]})
}

@(private = "file")
leave_out_unselected_programs :: proc(job: ^Job, graph: ^compiler.Graph) {
	for pkg in job.packages {
		node := compiler.find_node(graph, pkg.directory)
		if node == nil {
			continue
		}
		for &file in node.files {
			if file.path in job.selected {
				job.compiled.file_count += int(file.is_included)
				for &selected in job.selection.paths {
					is_meant := file.path == selected.path || !selected.is_file && workspace.is_inside(pkg.directory, selected.path)
					selected.is_built ||= file.is_included && is_meant
				}
			} else {
				file.is_checked = true
			}
		}
	}
	note_other_targets(job)
}

@(private = "file")
note_unreadable :: proc(job: ^Job, graph: ^compiler.Graph) {
	if job.failure != "" {
		return
	}
	unreadable := make([dynamic]string, context.temp_allocator)
	for pkg in job.packages {
		node := compiler.find_node(graph, pkg.directory)
		for file in pkg.files {
			is_wanted := file.path in job.selected && workspace.is_package_file(os.base(file.path), job.settings.target)
			if is_wanted && (node == nil || compiler.find_file(node, file.path) == nil) {
				append(&unreadable, shown_path(job, file.path))
			}
		}
	}
	if len(unreadable) > 0 {
		job.failure = strings.concatenate({"These files could not be read, so this is incomplete: ", strings.join(unreadable[:], ", ", context.temp_allocator)}, job.allocator)
	}
}

@(private = "file")
note_other_targets :: proc(job: ^Job) {
	if job.compiled.file_count == 0 {
		return
	}
	skipped := make([dynamic]string, context.temp_allocator)
	for selected in job.selection.paths {
		if !selected.is_built {
			append(&skipped, shown_path(job, selected.path))
		}
	}
	if len(skipped) > 0 {
		add_note(job, &job.compiled.notes, fmt.tprintf("This is not built for %s, so it was not checked: %s", job.settings.target.name, strings.join(skipped[:], ", ", context.temp_allocator)))
	}
}

@(private = "file")
run_check :: proc(job: ^Job, run: compiler.Run, check: compiler.Check) -> compiler.Verdict {
	context.allocator = context.temp_allocator
	prepared := compiler.prepare(run, check)
	for path, stamp in prepared.stamps {
		if path not_in job.stamps {
			job.stamps[strings.clone(path, job.allocator)] = stamp
		}
	}
	performed := compiler.perform(run, prepared)
	defer compiler.release_problems(performed.collected)
	if performed.verdict == .Failed {
		job.failure = failure_text(job, performed.failure, performed.detail)
	}
	if performed.verdict != .Checked {
		return performed.verdict
	}
	for reported in performed.files {
		for problem in reported.problems {
			add_problem(job, reported.file, problem)
		}
	}
	if performed.is_syntax_only {
		add_note(job, &job.compiled.notes, "Files with syntax errors, and code that imports them, were only partly checked. Fix those errors and check again.")
	}
	job.compiled.is_cut_short ||= compiler.may_be_cut_short(job.settings, performed.error_count)
	return .Checked
}

@(private = "file")
add_problem :: proc(job: ^Job, file: ^syntax.File, problem: compiler.Problem) {
	if !problem.is_syntax && !is_shown(job, file.path, problem.related) {
		add_hidden(job, file.path, problem.start, problem.message)
		return
	}
	related := make([dynamic]Found_Place, context.temp_allocator)
	for other in problem.related {
		if source := workspace.load_source(&job.sources, other.path); source != nil {
			append(&related, Found_Place{location_in(source, other.start), other.message})
			syntax.release(source)
		}
	}
	add_finding(job, &job.compiled.found, {location_in(file, problem.start), location_in(file, problem.end), problem.severity, problem.message, related[:]})
}

@(private = "file")
failure_text :: proc(job: ^Job, failure: compiler.Failure, detail := "") -> string {
	context.allocator = job.allocator
	line, _, _ := strings.partition(strings.trim_space(detail), "\n")
	switch failure {
	case .Missing:
		return strings.concatenate({"There is no compiler to check the code with", searched_instead(job), ". Put odin on the PATH, or set \"odin_root\" in " + workspace.CONFIG_NAME + "."})
	case .Too_Old:
		return strings.concatenate({"This Odin compiler is too old to report its errors", searched_instead(job), ". Please update Odin."})
	case .Crashed:
		return "The Odin compiler crashed, so its errors are incomplete."
	case .Timed_Out:
		return "The Odin compiler took too long and was stopped, so its errors are incomplete."
	case .Flooded:
		return "The Odin compiler reported too many errors to read. Please lower -max-error-count in " + workspace.CONFIG_NAME + "."
	case .Unreadable:
		return fmt.aprintf("The Odin compiler answered something unexpected: %s", line if line != "" else "nothing at all")
	case .Rejected:
		return fmt.aprintf("The Odin compiler refused to check this code: %s", line)
	case .No_Overlay, .No_Temporary_Directory, .Ignored_Flags:
	}
	return "The Odin compiler could not check this code."
}

@(private = "file")
searched_instead :: proc(job: ^Job) -> string {
	switch {
	case job.settings.warns_about_coroutines && job.settings.warns_readonly_pointers:
		return ", so only mistakes with coroutines and read-only pointer parameters were looked for"
	case job.settings.warns_about_coroutines:
		return ", so only mistakes with coroutines were looked for"
	case job.settings.warns_readonly_pointers:
		return ", so only read-only pointer parameters were looked for"
	}
	return ""
}
