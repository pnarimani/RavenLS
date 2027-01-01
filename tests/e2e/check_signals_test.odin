#+build darwin, linux
package e2e_tests

import "../testkit"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:time"

@(test)
stopping_a_check_stops_the_compiler :: proc(t: ^testing.T) {
	for signal in ([]posix.Signal{.SIGINT, .SIGTERM, .SIGHUP}) {
		expect_no_compiler_after(t, signal)
	}
}

@(private = "file")
expect_no_compiler_after :: proc(t: ^testing.T, signal: posix.Signal) {
	context.allocator = context.temp_allocator
	project := testkit.open_checked_project(t, "\n=== game/ravenls.json5\n{\"odin_root\": \"../compiler\"}\n=== game/game.odin\npackage game\n", uses_binary = true)
	defer testkit.close_checked_project(project)
	testkit.create_compiler(project.directory, "if [ \"$1\" = help ]; then exec \"$odin\" \"$@\"; fi\necho $$ > writing\nmv writing started\nexec sleep 30\n")
	game := testkit.path_in(project.directory, "game")
	process, error := os.process_start({command = {project.binary, "check"}, working_dir = game})
	testing.expect_value(t, error, nil)
	started: string
	for _ in 0 ..< 1000 {
		started = testkit.read_file(game, "started")
		if started != "" {
			break
		}
		time.sleep(10 * time.Millisecond)
	}
	compiler, is_number := strconv.parse_int(strings.trim_space(started))
	if !testing.expect(t, is_number, "the compiler did not start") {
		_ = os.process_kill(process)
		return
	}
	posix.kill(posix.pid_t(process.pid), signal)
	state, wait_error := os.process_wait(process, 10 * time.Second)
	testing.expect_value(t, wait_error, nil)
	testing.expectf(t, state.exited && state.exit_code != 0, "%v ended the check with %v", signal, state)
	is_running := posix.kill(posix.pid_t(compiler), posix.Signal(0)) == .OK
	testing.expectf(t, !is_running, "the compiler still runs after %v", signal)
	if is_running {
		posix.kill(posix.pid_t(compiler), .SIGKILL)
	}
}
