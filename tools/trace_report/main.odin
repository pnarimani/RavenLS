package trace_report

import "../traces"
import "core:os"

main :: proc() {
	answer := traces.run(os.args[1:], context.temp_allocator)
	if answer.problem != "" {
		_, _ = os.write_string(os.stderr, "trace-report: ")
		_, _ = os.write_string(os.stderr, answer.problem)
		_, _ = os.write_string(os.stderr, "\n")
		os.exit(1)
	}
	_, _ = os.write_string(os.stdout, answer.output)
}
