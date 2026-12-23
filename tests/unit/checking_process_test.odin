#+build darwin, linux
package unit_tests

import "../../src/services/checking"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:thread"
import "core:time"

@(private = "file")
LIMITS :: checking.Process_Limits{10 * time.Second, 4 << 20}

@(private = "file")
run_script :: proc(slot: ^checking.Process_Slot, script: string, limits := LIMITS) -> checking.Outcome {
	return checking.run_program(slot, {command = {"/bin/bash", "-c", script}, directory = "/", odin_root = "/some odin"}, limits, context.temp_allocator)
}

@(private = "file")
temporary_directory :: proc() -> string {
	context.allocator = context.temp_allocator
	return testkit.create_directory(nil)
}

@(private = "file")
Cancelling :: struct {
	slot:       checking.Process_Slot,
	started_by: string,
}

@(private = "file")
cancel_once_started :: proc(cancelling: ^Cancelling) {
	for !os.exists(cancelling.started_by) {
		time.sleep(time.Millisecond)
	}
	checking.cancel_process(&cancelling.slot)
}

@(private = "file")
expect_gone :: proc(t: ^testing.T, output: string, loc := #caller_location) {
	pid, is_number := strconv.parse_int(strings.trim_space(output))
	testing.expectf(t, is_number, "no process id in %q", output, loc = loc)
	started := time.tick_now()
	for posix.kill(posix.pid_t(pid), .NONE) == .OK {
		if time.tick_since(started) > 5 * time.Second {
			testing.expect(t, false, "the process is still there", loc = loc)
			return
		}
		time.sleep(time.Millisecond)
	}
}

@(test)
a_program_returns_everything_it_wrote :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	outcome := run_script(&slot, `pwd; echo "$ODIN_ROOT" >&2; cat; exit 3`)
	testing.expect_value(t, outcome.ending, checking.Ending.Finished)
	testing.expect_value(t, outcome.exit_code, 3)
	testing.expect_value(t, outcome.output, "/\n/some odin\n")
}

@(test)
a_long_report_arrives_completely :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	outcome := run_script(&slot, "head -c 1000000 /dev/zero | tr '\\0' x")
	testing.expect_value(t, len(outcome.output), 1_000_000)
}

@(test)
a_crash_is_told_apart_from_an_exit :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	outcome := run_script(&slot, "kill -SEGV $$")
	testing.expect_value(t, outcome.ending, checking.Ending.Finished)
	testing.expect_value(t, outcome.signal, int(posix.Signal.SIGSEGV))
}

@(test)
a_missing_program_is_reported :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	outcome := checking.run_program(&slot, {command = {"/no/such/odin"}}, LIMITS, context.temp_allocator)
	testing.expect_value(t, outcome.ending, checking.Ending.Not_Started)
}

@(test)
cancelling_ends_a_program_and_its_children_at_once :: proc(t: ^testing.T) {
	directory := temporary_directory()
	defer testkit.remove_directory(directory)
	cancelling := Cancelling {
		started_by = testkit.path_in(directory, "child", context.temp_allocator),
	}
	canceller := thread.create_and_start_with_poly_data(&cancelling, cancel_once_started)
	defer thread.destroy(canceller)
	outcome := run_script(&cancelling.slot, fmt.tprintf("sleep 100 & echo $!; touch '%s'; wait", cancelling.started_by))
	testing.expect_value(t, outcome.ending, checking.Ending.Cancelled)
	expect_gone(t, outcome.output)
}

@(test)
programs_run_at_a_low_priority :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	outcome := run_script(&slot, "for i in $(seq 200); do nice=$(ps -o nice= -p $$); [ $nice -eq 10 ] && break; sleep 0.01; done; echo $nice")
	testing.expect_value(t, strings.trim_space(outcome.output), "10")
}

@(test)
cancelling_does_not_wait_for_a_child_that_escaped :: proc(t: ^testing.T) {
	directory := temporary_directory()
	defer testkit.remove_directory(directory)
	cancelling := Cancelling {
		started_by = testkit.path_in(directory, "child", context.temp_allocator),
	}
	canceller := thread.create_and_start_with_poly_data(&cancelling, cancel_once_started)
	defer thread.destroy(canceller)
	started := time.tick_now()
	script := fmt.tprintf("perl -e 'setpgrp; open(F, \">\", \"%s\"); sleep 6' & wait", cancelling.started_by)
	testing.expect_value(t, run_script(&cancelling.slot, script).ending, checking.Ending.Cancelled)
	testing.expect(t, time.tick_since(started) < 4 * time.Second)
}

@(test)
nothing_starts_once_cancelled_until_it_is_allowed_again :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	checking.cancel_process(&slot)
	testing.expect_value(t, run_script(&slot, "echo started"), checking.Outcome{ending = .Cancelled})
	checking.allow_process(&slot)
	testing.expect_value(t, run_script(&slot, "echo started").output, "started\n")
}

@(test)
a_program_that_hangs_is_stopped :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	outcome := run_script(&slot, "echo $$; sleep 100", {2 * time.Second, 1 << 20})
	testing.expect_value(t, outcome.ending, checking.Ending.Timed_Out)
	expect_gone(t, outcome.output)
	outcome = run_script(&slot, "exec >&- 2>&-; sleep 100", {50 * time.Millisecond, 1 << 20})
	testing.expect_value(t, outcome.ending, checking.Ending.Timed_Out)
}

@(test)
endless_output_is_stopped :: proc(t: ^testing.T) {
	slot: checking.Process_Slot
	outcome := run_script(&slot, "yes", {10 * time.Second, 1 << 20})
	testing.expect_value(t, outcome.ending, checking.Ending.Flooded)
	testing.expect(t, len(outcome.output) <= 1 << 20)
}

@(test)
programs_inherit_neither_ignored_signals_nor_open_files :: proc(t: ^testing.T) {
	posix.signal(.SIGPIPE, auto_cast posix.SIG_IGN)
	slot: checking.Process_Slot
	outcome := run_script(&slot, "kill -PIPE $$; echo survived")
	testing.expect_value(t, outcome.signal, int(posix.Signal.SIGPIPE))
	testing.expect_value(t, outcome.output, "")
	when ODIN_OS == .Darwin {
		null := posix.open("/dev/null", {.WRONLY})
		defer posix.close(null)
		inherited := posix.FD(143)
		testing.expect_value(t, posix.dup2(null, inherited), inherited)
		defer posix.close(inherited)
		outcome = run_script(&slot, "if { true >&143; } 2>/dev/null; then echo inherited; else echo closed; fi")
		testing.expect_value(t, outcome.output, "closed\n")
	}
}

@(test)
programs_leave_no_open_files_behind :: proc(t: ^testing.T) {
	RUNS :: 300
	open_files :: proc() -> int {
		files, _ := os.read_all_directory_by_path("/dev/fd", context.temp_allocator)
		return len(files)
	}
	slot: checking.Process_Slot
	before := open_files()
	for _ in 0 ..< RUNS {
		outcome := checking.run_program(&slot, {command = {"/usr/bin/true"}}, LIMITS, context.temp_allocator)
		testing.expect_value(t, outcome.ending, checking.Ending.Finished)
	}
	after := open_files()
	testing.expectf(t, after < before + RUNS / 2, "%d files were open before and %d after", before, after)
}
