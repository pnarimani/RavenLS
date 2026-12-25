package check

import "../lsp"
import "core:encoding/json"
import "core:fmt"
import "core:strings"

Place :: struct {
	path:         string,
	line, column: int,
}

Finding :: struct {
	using place:          Place,
	end_line, end_column: int,
	severity:             lsp.Diagnostic_Severity,
	message:              string,
	related:              []Related_Place,
}

Related_Place :: struct {
	using place: Place,
	message:     string,
}

Report :: struct {
	findings:     []Finding,
	file_count:   int,
	hidden_count: int,
	notes:        []string,
	failure:      string,
}

@(private = "file")
SEVERITIES := [lsp.Diagnostic_Severity]string {
	.Error       = "error",
	.Warning     = "warning",
	.Information = "information",
	.Hint        = "hint",
}

exit_code_of :: proc(report: Report) -> int {
	if report.failure != "" {
		return 2
	}
	for finding in report.findings {
		if finding.severity == .Error || finding.severity == .Warning {
			return 1
		}
	}
	return 0
}

write_text :: proc(report: Report, allocator := context.allocator) -> (output, messages: string) {
	written := strings.builder_make(allocator)
	counts: [lsp.Diagnostic_Severity]int
	for finding in report.findings {
		counts[finding.severity] += 1
		message, _ := strings.replace_all(finding.message, "\n", "\n    ", context.temp_allocator)
		fmt.sbprintf(&written, "%s:%d:%d: %s: %s\n", finding.path, finding.line, finding.column, SEVERITIES[finding.severity], message)
		for related in finding.related {
			fmt.sbprintf(&written, "    %s:%d:%d: %s\n", related.path, related.line, related.column, related.message)
		}
	}
	if len(report.findings) > 0 || report.failure == "" {
		write_counts(&written, counts)
		fmt.sbprintf(&written, " in %d %s\n", report.file_count, "file" if report.file_count == 1 else "files")
	}

	told := strings.builder_make(allocator)
	for note in report.notes {
		fmt.sbprintf(&told, "note: %s\n", note)
	}
	if report.hidden_count > 0 {
		fmt.sbprintf(&told, "note: %d %s not shown.\n", report.hidden_count, "problem in other files is" if report.hidden_count == 1 else "problems in other files are")
	}
	if report.failure != "" {
		fmt.sbprintf(&told, "failed: %s\n", report.failure)
	}
	return strings.to_string(written), strings.to_string(told)
}

@(private = "file")
write_counts :: proc(written: ^strings.Builder, counts: [lsp.Diagnostic_Severity]int) {
	kinds := 0
	for count in counts {
		kinds += int(count > 0)
	}
	if kinds == 0 {
		strings.write_string(written, "No problems")
	}
	named := 0
	for count, severity in counts {
		if count == 0 {
			continue
		}
		if named > 0 {
			strings.write_string(written, " and " if named == kinds - 1 else ", ")
		}
		fmt.sbprintf(written, "%d %s%s", count, SEVERITIES[severity], "" if count == 1 else "s")
		named += 1
	}
}

write_json :: proc(report: Report, allocator := context.allocator) -> string {
	Written_Place :: struct {
		path:    string `json:"path"`,
		line:    int `json:"line"`,
		column:  int `json:"column"`,
		message: string `json:"message"`,
	}
	Written_Problem :: struct {
		path:       string `json:"path"`,
		line:       int `json:"line"`,
		column:     int `json:"column"`,
		end_line:   int `json:"end_line"`,
		end_column: int `json:"end_column"`,
		severity:   string `json:"severity"`,
		message:    string `json:"message"`,
		related:    []Written_Place `json:"related"`,
	}
	Written_Report :: struct {
		problems: []Written_Problem `json:"problems"`,
		files:    int `json:"files"`,
		hidden:   int `json:"hidden"`,
		notes:    []string `json:"notes"`,
		failure:  string `json:"failure"`,
	}

	problems := make([]Written_Problem, len(report.findings), context.temp_allocator)
	for finding, i in report.findings {
		related := make([]Written_Place, len(finding.related), context.temp_allocator)
		for other, k in finding.related {
			related[k] = {other.path, other.line, other.column, other.message}
		}
		problems[i] = {finding.path, finding.line, finding.column, finding.end_line, finding.end_column, SEVERITIES[finding.severity], finding.message, related}
	}
	encoded, _ := json.marshal(Written_Report{problems, report.file_count, report.hidden_count, report.notes, report.failure}, allocator = context.temp_allocator)
	return strings.concatenate({string(encoded), "\n"}, allocator)
}
