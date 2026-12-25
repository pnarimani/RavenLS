#+build darwin, linux
package unit_tests

import "../../src/compiler"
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
LIMITS :: compiler.Process_Limits{2 * time.Minute, 4 << 20}

@(private = "file")
run_script :: proc(slot: ^compiler.Process_Slot, script: string, limits := LIMITS) -> compiler.Outcome {
	return compiler.run_program(slot, {command = {"/bin/bash", "-c", script}, directory = "/", odin_root = "/some odin"}, limits, context.temp_allocator)
}

@(private = "file")
temporary_directory :: proc() -> string {
	context.allocator = context.temp_allocator
	return testkit.create_directory(nil)
}

@(private = "file")
Cancelling :: struct {
	slot:       compiler.Process_Slot,
	started_by: string,
}

@(private = "file")
cancel_once_started :: proc(cancelling: ^Cancelling) {
	started := time.tick_now()
	for !os.exists(cancelling.started_by) && time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		time.sleep(time.Millisecond)
	}
	compiler.cancel_process(&cancelling.slot)
}

@(private = "file")
child_of :: proc(t: ^testing.T, cancelling: Cancelling, loc := #caller_location) -> (child: posix.pid_t, ok: bool) {
	content, _ := os.read_entire_file(cancelling.started_by, context.temp_allocator)
	number := strings.trim_space(string(content))
	pid, is_number := strconv.parse_int(number)
	testing.expectf(t, is_number, "no process id in %q", number, loc = loc)
	return posix.pid_t(pid), is_number
}

@(private = "file")
expect_gone :: proc(t: ^testing.T, process: posix.pid_t, loc := #caller_location) {
	started := time.tick_now()
	for posix.kill(process, .NONE) == .OK {
		if time.tick_since(started) > testkit.ANSWER_TIMEOUT {
			testing.expect(t, false, "the process is still there", loc = loc)
			return
		}
		time.sleep(time.Millisecond)
	}
}

@(test)
a_program_returns_everything_it_wrote :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
	outcome := run_script(&slot, `pwd; echo "$ODIN_ROOT" >&2; cat; exit 3`)
	testing.expect_value(t, outcome.ending, compiler.Ending.Finished)
	testing.expect_value(t, outcome.exit_code, 3)
	testing.expect_value(t, outcome.output, "/\n/some odin\n")
}

@(test)
a_long_report_arrives_completely :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
	outcome := run_script(&slot, "head -c 1000000 /dev/zero | tr '\\0' x")
	testing.expect_value(t, len(outcome.output), 1_000_000)
}

@(test)
a_crash_is_told_apart_from_an_exit :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
	outcome := run_script(&slot, "kill -SEGV $$")
	testing.expect_value(t, outcome.ending, compiler.Ending.Finished)
	testing.expect_value(t, outcome.signal, int(posix.Signal.SIGSEGV))
}

@(test)
a_missing_program_is_reported :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
	outcome := compiler.run_program(&slot, {command = {"/no/such/odin"}}, LIMITS, context.temp_allocator)
	testing.expect_value(t, outcome.ending, compiler.Ending.Not_Started)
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
	outcome := run_script(&cancelling.slot, fmt.tprintf("sleep 1000 & echo $! > '%s.new'; mv '%s.new' '%s'; wait", cancelling.started_by, cancelling.started_by, cancelling.started_by))
	testing.expect_value(t, outcome.ending, compiler.Ending.Cancelled)
	if child, is_known := child_of(t, cancelling); is_known {
		expect_gone(t, child)
	}
}

@(test)
a_requested_cancellation_ends_a_program_that_closed_its_output :: proc(t: ^testing.T) {
	for closing in ([]string{"", "exec >&- 2>&-; "}) {
		slot: compiler.Process_Slot
		requester := thread.create_and_start_with_poly_data(&slot, proc(slot: ^compiler.Process_Slot) {
			time.sleep(100 * time.Millisecond)
			compiler.request_cancellation(slot)
		})
		defer thread.destroy(requester)
		started := time.tick_now()
		outcome := run_script(&slot, strings.concatenate({closing, "sleep 1000"}, context.temp_allocator))
		testing.expect_value(t, outcome.ending, compiler.Ending.Cancelled)
		testing.expect(t, time.tick_since(started) < LIMITS.duration / 2)
		expect_gone(t, slot.process)
	}
}

@(test)
programs_run_at_a_low_priority :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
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
	script := fmt.tprintf("perl -e 'setpgrp; open(F, \">\", \"%s.new\"); print F $$; close(F); rename(\"%s.new\", \"%s\"); sleep 1000' & wait", cancelling.started_by, cancelling.started_by, cancelling.started_by)
	started := time.tick_now()
	testing.expect_value(t, run_script(&cancelling.slot, script).ending, compiler.Ending.Cancelled)
	testing.expect(t, time.tick_since(started) < LIMITS.duration / 2)
	if child, is_known := child_of(t, cancelling); is_known {
		testing.expect_value(t, posix.kill(child, .SIGKILL), posix.result.OK)
	}
}

@(test)
nothing_starts_once_cancelled_until_it_is_allowed_again :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
	compiler.cancel_process(&slot)
	testing.expect_value(t, run_script(&slot, "echo started"), compiler.Outcome{ending = .Cancelled})
	compiler.allow_process(&slot)
	testing.expect_value(t, run_script(&slot, "echo started").output, "started\n")
}

@(test)
a_program_that_hangs_is_stopped :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
	for script in ([]string{"sleep 1000", "exec >&- 2>&-; sleep 1000"}) {
		outcome := run_script(&slot, script, {500 * time.Millisecond, 1 << 20})
		testing.expect_value(t, outcome.ending, compiler.Ending.Timed_Out)
		expect_gone(t, slot.process)
	}
}

@(test)
endless_output_is_stopped :: proc(t: ^testing.T) {
	slot: compiler.Process_Slot
	outcome := run_script(&slot, "yes", {LIMITS.duration, 1 << 20})
	testing.expect_value(t, outcome.ending, compiler.Ending.Flooded)
	testing.expect(t, len(outcome.output) <= 1 << 20)
}

@(test)
programs_inherit_neither_ignored_signals_nor_open_files :: proc(t: ^testing.T) {
	posix.signal(.SIGPIPE, auto_cast posix.SIG_IGN)
	slot: compiler.Process_Slot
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
	slot: compiler.Process_Slot
	before := open_files()
	for _ in 0 ..< RUNS {
		outcome := compiler.run_program(&slot, {command = {"/usr/bin/true"}}, LIMITS, context.temp_allocator)
		testing.expect_value(t, outcome.ending, compiler.Ending.Finished)
	}
	after := open_files()
	testing.expectf(t, after < before + RUNS / 2, "%d files were open before and %d after", before, after)
}
