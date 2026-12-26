package ravenls

import "core:fmt"
import "core:os"
import "check"
import "features"
import "server"
import "services"

main :: proc() {
	if len(os.args) > 1 && os.args[1] == "--version" {
		fmt.println("ravenls", server.VERSION)
		return
	}
	if len(os.args) > 1 && os.args[1] == "check" {
		os.exit(check_project(os.args[2:]))
	}
	os.exit(server.run_stdio(features.ALL, services.ALL))
}

@(private = "file")
check_project :: proc(arguments: []string) -> (exit_code: int) {
	directory, _ := os.get_working_directory(context.temp_allocator)
	interruption := new(check.Interruption)
	check.stop_on_signals(interruption)
	answer := check.run(arguments, directory, interruption = interruption, allocator = context.temp_allocator)
	check.end_with_signal()
	_, _ = os.write_string(os.stdout, answer.output)
	_, _ = os.write_string(os.stderr, answer.messages)
	return answer.exit_code
}
