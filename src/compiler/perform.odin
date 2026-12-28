package compiler

import "../snapshot"
import "../syntax"
import "../trace"
import "../workspace"

Run :: struct {
	using reading: Reading,
	compiler:      Compiler,
	directory:     string,
	slot:          ^Process_Slot,
}

may_be_cut_short :: proc(settings: ^workspace.Settings, error_count: int) -> bool {
	MOST_COUNTS_PER_ERROR :: 2
	return error_count * MOST_COUNTS_PER_ERROR >= max_errors(settings)
}

changed_since :: proc(stamps: map[string]workspace.Stamp) -> bool {
	for path, stamp in stamps {
		if now, _ := workspace.stamp_of(path); now != stamp {
			return true
		}
	}
	return false
}

Prepared :: struct {
	check:   Check,
	covered: []string,
	stamps:  map[string]workspace.Stamp,
	program: Program,
}

Verdict :: enum {
	Checked,
	Separated,
	Outdated,
	Cancelled,
	Failed,
}

Performed :: struct {
	verdict:         Verdict,
	using collected: Collected,
	error_count:     int,
	failure:         Failure,
	detail:          string,
}

prepare :: proc(run: Run, check: Check, allocator := context.allocator) -> Prepared {
	trace.zone("compiler: prepare")
	covered := covered_directories(run.graph, check, allocator)
	stamps := make(map[string]workspace.Stamp, context.temp_allocator)
	for directory in covered {
		for file in find_node(run.graph, directory).files {
			note_stamp(run, &stamps, file.path)
		}
	}
	if check.single_file != "" {
		note_stamp(run, &stamps, check.single_file)
	}
	settings := run.view.settings
	program := Program {
		command   = command_for(run.compiler.path, settings, run.compiler.abilities, check, context.temp_allocator),
		directory = run.directory,
		odin_root = settings.odin_root,
	}
	return {check, covered, stamps, program}
}

perform :: proc(run: Run, prepared: Prepared, allocator := context.allocator) -> Performed {
	outcome := run_program(run.slot, prepared.program, CHECK_LIMITS, context.temp_allocator)
	return conclude(run, prepared, outcome, allocator)
}

conclude :: proc(run: Run, prepared: Prepared, outcome: Outcome, allocator := context.allocator) -> (performed: Performed) {
	trace.zone("compiler: conclude")
	check := prepared.check
	if outcome.ending == .Cancelled {
		return {verdict = .Cancelled}
	}
	context.allocator = context.temp_allocator
	report, failure, detail := judge(outcome)
	if problem, has_failed := failure.?; has_failed {
		return {verdict = .Failed, failure = problem, detail = detail}
	}
	if separate_programs(run.graph, run.view, check, package_conflicts(report)) {
		return {verdict = .Separated}
	}
	performed.collected = collect_problems(run.reading, prepared.covered, report, prepared.stamps, allocator)
	performed.error_count = len(report.errors)
	broken := performed.broken if performed.is_syntax_only else nil
	switch {
	case len(performed.outdated) > 0:
		performed.verdict = .Outdated
	case separate_programs(run.graph, run.view, check, checked_alone(run.graph, broken)):
		release_problems(performed.collected)
		return {verdict = .Separated}
	case:
		finish_check(run.graph, run.view, check, broken)
	}
	return
}

release_problems :: proc(collected: Collected) {
	for reported in collected.files {
		syntax.release(reported.file)
	}
}

note_stamps :: proc(run: Run, stamps: ^map[string]workspace.Stamp, paths: []string) {
	for path in paths {
		note_stamp(run, stamps, path)
	}
}

@(private = "file")
note_stamp :: proc(run: Run, stamps: ^map[string]workspace.Stamp, path: string) {
	if !run.uses_open_text || snapshot.find_open_file(run.view, path) == nil {
		stamps[path], _ = workspace.stamp_of(path)
	}
}
