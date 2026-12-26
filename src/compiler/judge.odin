package compiler

import "../trace"
import format "core:odin/tool-format"
import "core:strings"

judge :: proc(outcome: Outcome) -> (report: format.Diagnostics, failure: Maybe(Failure), detail: string) {
	trace.zone("compiler: judge")
	trace.note("compiler: output bytes", len(outcome.output))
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
