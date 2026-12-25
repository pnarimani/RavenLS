package check

import "../compiler"
import "../syntax"
import "../workspace"
import "core:fmt"
import "core:strings"

@(private = "file")
MAX_ATTEMPTS :: 3

@(private)
compile :: proc(job: ^Job) {
	context.allocator = job.heap
	slot: compiler.Process_Slot
	tool: compiler.Compiler
	defer delete(tool.path)
	failure := compiler.find(&tool, job.settings, &slot)
	for _ in 0 ..< MAX_ATTEMPTS {
		job.compiled = {
			found  = make([dynamic]Found, job.allocator),
			notes  = make([dynamic]string, job.allocator),
			hidden = make(map[string]bool, job.allocator),
		}
		if compile_once(job, tool, failure, &slot) != .Outdated {
			return
		}
	}
	job.failure = "The code kept changing while it was checked, so the errors of the compiler are incomplete. Check again."
}

@(private = "file")
compile_once :: proc(job: ^Job, tool: compiler.Compiler, failure: Maybe(compiler.Failure), slot: ^compiler.Process_Slot) -> compiler.Verdict {
	graph: compiler.Graph
	compiler.init_graph(&graph)
	defer compiler.destroy_graph(&graph)
	graph.checks_closed_programs = true
	for pkg in job.packages {
		compiler.want_directory(&graph, job.view, pkg.directory)
	}
	leave_out_unselected_programs(job, &graph)

	if problem, has_failed := failure.?; has_failed {
		job.failure = failure_text(job, problem)
		return .Failed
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
		check, has_work := compiler.next_check(&graph, job.view, tool.abilities)
		if !has_work {
			return .Checked
		}
		verdict := run_check(job, run, check)
		if verdict == .Failed || verdict == .Cancelled || verdict == .Outdated {
			return verdict
		}
		free_all(context.temp_allocator)
	}
}

@(private = "file")
leave_out_unselected_programs :: proc(job: ^Job, graph: ^compiler.Graph) {
	for pkg in job.packages {
		node := compiler.find_node(graph, pkg.directory)
		if node == nil {
			continue
		}
		for &file in node.files {
			if is_selected(job.selection, file.path) {
				job.compiled.file_count += int(file.is_included)
			} else {
				file.is_checked = true
			}
		}
	}
}

@(private = "file")
run_check :: proc(job: ^Job, run: compiler.Run, check: compiler.Check) -> compiler.Verdict {
	context.allocator = context.temp_allocator
	performed := compiler.perform(run, compiler.prepare(run, check))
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
	if limit := compiler.max_errors(job.settings); performed.error_count >= limit {
		add_note(job, &job.compiled.notes, fmt.tprintf("The compiler stopped after %d errors, so there may be more.", limit))
	}
	return .Checked
}

@(private = "file")
add_problem :: proc(job: ^Job, file: ^syntax.File, problem: compiler.Problem) {
	if !problem.is_syntax && !is_selected(job.selection, file.path) {
		key := fmt.aprintf("%s:%d:%s", file.path, problem.start, problem.message, allocator = job.allocator)
		job.compiled.hidden[key] = true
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
		return "There is no compiler to check the code with, so only mistakes with coroutines were looked for." + (" Put odin on the PATH, or set \"odin_root\" in " + workspace.CONFIG_NAME + ".")
	case .Too_Old:
		return "This Odin compiler is too old to report its errors, so only mistakes with coroutines were looked for. Please update Odin."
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
