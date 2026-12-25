package check

import "../compiler"
import "../syntax"
import "../workspace"
import "core:fmt"
import "core:strings"

@(private)
compile :: proc(job: ^Job) {
	context.allocator = job.heap
	settings := job.settings
	graph: compiler.Graph
	compiler.init_graph(&graph)
	defer compiler.destroy_graph(&graph)
	graph.checks_closed_programs = true
	for pkg in job.packages {
		compiler.want_directory(&graph, job.view, pkg.directory)
	}
	leave_out_unselected_programs(job, &graph)

	found: compiler.Compiler
	defer delete(found.path)
	slot: compiler.Process_Slot
	if failure, has_failed := compiler.find(&found, settings, &slot).?; has_failed {
		job.failure = failure_text(job, failure)
		return
	}
	if ignored := compiler.ignored_flags(settings, context.temp_allocator); len(ignored) > 0 {
		add_note(job, fmt.tprintf("These check_flags in %s do not work here and are ignored: %s", workspace.CONFIG_NAME, strings.join(ignored, ", ", context.temp_allocator)))
	}
	for {
		check := compiler.next_check(&graph, job.view, found.abilities) or_break
		if !run_check(job, &graph, found, &slot, check) {
			return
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
				job.file_count += int(file.is_included)
			} else {
				file.is_checked = true
			}
		}
	}
}

@(private = "file")
run_check :: proc(job: ^Job, graph: ^compiler.Graph, found: compiler.Compiler, slot: ^compiler.Process_Slot, check: compiler.Check) -> bool {
	context.allocator = context.temp_allocator
	settings := job.settings
	program := compiler.Program {
		command   = compiler.command_for(found.path, settings, found.abilities, check),
		directory = job.selection.project,
		odin_root = settings.odin_root,
	}
	report, failure, detail := compiler.judge(compiler.run_program(slot, program, compiler.CHECK_LIMITS))
	if problem, has_failed := failure.?; has_failed {
		job.failure = failure_text(job, problem, detail)
		return false
	}
	if compiler.separate_programs(graph, job.view, check, compiler.package_conflicts(report)) {
		return true
	}
	covered := compiler.covered_directories(graph, check)
	collected := compiler.collect_problems({graph, job.view, false, .Utf8}, covered, report, nil)
	for reported in collected.files {
		for problem in reported.problems {
			add_problem(job, reported.file, problem)
		}
		syntax.release(reported.file)
	}
	if collected.is_syntax_only {
		add_note(job, "Files with syntax errors, and code that imports them, were only partly checked. Fix those errors and check again.")
	}
	if limit := compiler.max_errors(settings); len(report.errors) >= limit {
		add_note(job, fmt.tprintf("The compiler stopped after %d errors, so there may be more.", limit))
	}
	compiler.finish_check(graph, check, collected.broken if collected.is_syntax_only else nil)
	return true
}

@(private = "file")
add_problem :: proc(job: ^Job, file: ^syntax.File, problem: compiler.Problem) {
	if !problem.is_syntax && !is_selected(job.selection, file.path) {
		key := fmt.aprintf("%s:%d:%s", file.path, problem.start, problem.message, allocator = job.allocator)
		job.hidden[key] = true
		return
	}
	related := make([dynamic]Found_Place, context.temp_allocator)
	for other in problem.related {
		if source := workspace.load_source(&job.sources, other.path); source != nil {
			append(&related, Found_Place{location_in(source, other.start), other.message})
			syntax.release(source)
		}
	}
	add_finding(job, {location_in(file, problem.start), location_in(file, problem.end), problem.severity, problem.message, related[:]})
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
