#+build darwin, linux
package compiler

import "../trace"
import "base:intrinsics"
import "core:c"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:time"

when ODIN_OS == .Darwin {
	foreign import system "system:System"
} else {
	foreign import system "system:c"
}

@(private)
Process :: posix.pid_t

@(private = "file")
Opaque :: struct #align (16) {
	storage: [512]byte,
}

@(private = "file")
SET_PROCESS_GROUP :: 0x02
@(private = "file")
SET_DEFAULT_SIGNALS :: 0x04
@(private = "file")
CLOSE_OTHER_FILES :: 0x4000 when ODIN_OS == .Darwin else 0
@(private = "file")
LOW_PRIORITY :: 10
@(private = "file")
EXIT_POLL_INTERVAL :: 100 * time.Microsecond
@(private = "file")
CANCEL_POLL_INTERVAL :: 20 * time.Millisecond

@(private = "file")
foreign system {
	posix_spawn_file_actions_init :: proc "c" (actions: ^Opaque) -> c.int ---
	posix_spawn_file_actions_destroy :: proc "c" (actions: ^Opaque) -> c.int ---
	posix_spawn_file_actions_adddup2 :: proc "c" (actions: ^Opaque, from, to: posix.FD) -> c.int ---
	posix_spawn_file_actions_addopen :: proc "c" (actions: ^Opaque, file: posix.FD, path: cstring, flags: c.int, mode: posix._mode_t) -> c.int ---
	posix_spawn_file_actions_addchdir_np :: proc "c" (actions: ^Opaque, path: cstring) -> c.int ---
	posix_spawnattr_init :: proc "c" (attributes: ^Opaque) -> c.int ---
	posix_spawnattr_destroy :: proc "c" (attributes: ^Opaque) -> c.int ---
	posix_spawnattr_setflags :: proc "c" (attributes: ^Opaque, flags: c.short) -> c.int ---
	posix_spawnattr_setsigdefault :: proc "c" (attributes: ^Opaque, signals: ^posix.sigset_t) -> c.int ---
}

@(private)
kill_process :: proc(process: Process) {
	posix.killpg(process, .SIGKILL)
}

run_program :: proc(slot: ^Process_Slot, program: Program, limits: Process_Limits, allocator := context.allocator) -> (outcome: Outcome) {
	trace.zone("compiler: run program")
	if is_process_cancelled(slot) {
		return {ending = .Cancelled}
	}
	started := time.tick_now()
	intrinsics.atomic_store(&last_start, time.tick_now()._nsec)
	process, output, is_started := spawn(program)
	if !is_started {
		return {ending = .Not_Started}
	}

	{
		sync.guard(&slot.mutex)
		slot.process = process
		slot.is_running = true
		if is_process_cancelled(slot) {
			kill_process(process)
		}
	}

	outcome.output, outcome.ending = read_output(slot, output, started, limits, allocator)
	posix.close(output)
	if outcome.ending != .Finished {
		kill_process(process)
	}
	status := wait_for_exit(slot, started, limits, &outcome.ending)
	if posix.WIFSIGNALED(status) {
		outcome.signal = int(posix.WTERMSIG(status))
		if is_process_cancelled(slot) {
			outcome.ending = .Cancelled
		}
	} else {
		outcome.exit_code = int(posix.WEXITSTATUS(status))
	}
	return
}

@(private = "file")
spawning: sync.Mutex

@(private = "file")
spawn :: proc(program: Program) -> (process: Process, output: posix.FD, ok: bool) {
	trace.zone("compiler: spawn")
	sync.guard(&spawning)
	ends: [2]posix.FD
	if posix.pipe(&ends) != .OK {
		return
	}
	posix.fcntl(ends[0], .SETFD, i32(posix.FD_CLOEXEC))
	posix.fcntl(ends[1], .SETFD, i32(posix.FD_CLOEXEC))
	defer posix.close(ends[1])

	actions: Opaque
	posix_spawn_file_actions_init(&actions)
	defer posix_spawn_file_actions_destroy(&actions)
	posix_spawn_file_actions_addopen(&actions, posix.STDIN_FILENO, "/dev/null", 0, {})
	posix_spawn_file_actions_adddup2(&actions, ends[1], posix.STDOUT_FILENO)
	posix_spawn_file_actions_adddup2(&actions, ends[1], posix.STDERR_FILENO)
	if program.directory != "" {
		posix_spawn_file_actions_addchdir_np(&actions, strings.clone_to_cstring(program.directory, context.temp_allocator))
	}

	attributes: Opaque
	posix_spawnattr_init(&attributes)
	defer posix_spawnattr_destroy(&attributes)
	posix_spawnattr_setflags(&attributes, SET_PROCESS_GROUP | SET_DEFAULT_SIGNALS | CLOSE_OTHER_FILES)
	broken_pipe: posix.sigset_t
	posix.sigemptyset(&broken_pipe)
	posix.sigaddset(&broken_pipe, .SIGPIPE)
	posix_spawnattr_setsigdefault(&attributes, &broken_pipe)

	arguments := make([]cstring, len(program.command) + 1, context.temp_allocator)
	for part, i in program.command {
		arguments[i] = strings.clone_to_cstring(part, context.temp_allocator)
	}
	environment := environment_with(program.odin_root)
	if posix.posix_spawn(&process, arguments[0], &actions, &attributes, raw_data(arguments), raw_data(environment)) != nil {
		posix.close(ends[0])
		return
	}
	posix.setpriority(.PROCESS, posix.id_t(process), LOW_PRIORITY)
	return process, ends[0], true
}

@(private = "file")
environment_with :: proc(odin_root: string) -> []cstring {
	environment := make([dynamic]cstring, context.temp_allocator)
	for i := 0; posix.environ[i] != nil; i += 1 {
		if odin_root == "" || !strings.has_prefix(string(posix.environ[i]), "ODIN_ROOT=") {
			append(&environment, posix.environ[i])
		}
	}
	if odin_root != "" {
		append(&environment, strings.clone_to_cstring(strings.concatenate({"ODIN_ROOT=", odin_root}, context.temp_allocator), context.temp_allocator))
	}
	append(&environment, nil)
	return environment[:]
}

@(private = "file")
read_output :: proc(slot: ^Process_Slot, output: posix.FD, started: time.Tick, limits: Process_Limits, allocator := context.allocator) -> (text: string, ending: Ending) {
	trace.zone("compiler: read output")
	collected := make([dynamic]byte, 0, 16 << 10, allocator)
	for {
		if len(collected) == limits.output_bytes {
			return string(collected[:]), .Flooded
		}
		remaining := limits.duration - time.tick_since(started)
		if remaining <= 0 {
			return string(collected[:]), .Timed_Out
		}
		waiting := posix.pollfd {
			fd     = output,
			events = {.IN},
		}
		has_news := posix.poll(&waiting, 1, c.int(time.duration_milliseconds(min(remaining, CANCEL_POLL_INTERVAL))) + 1) > 0
		if is_process_cancelled(slot) {
			return string(collected[:]), .Cancelled
		}
		if !has_news {
			continue
		}
		reserve(&collected, min(limits.output_bytes, max(cap(collected), 2 * len(collected))))
		room := min(cap(collected), limits.output_bytes) - len(collected)
		count := posix.read(output, raw_data(collected)[len(collected):], uint(room))
		switch {
		case count > 0:
			non_zero_resize(&collected, len(collected) + count)
		case count == 0:
			return string(collected[:]), .Finished
		case posix.errno() != .EINTR:
			return string(collected[:]), .Finished
		}
	}
}

@(private = "file")
wait_for_exit :: proc(slot: ^Process_Slot, started: time.Tick, limits: Process_Limits, ending: ^Ending) -> (status: c.int) {
	trace.zone("compiler: wait for exit")
	for !has_exited(slot, &status, ending^) {
		if ending^ == .Finished && time.tick_since(started) > limits.duration {
			ending^ = .Timed_Out
			kill_process(slot.process)
		}
		if ending^ == .Finished && is_process_cancelled(slot) {
			ending^ = .Cancelled
			kill_process(slot.process)
		}
		time.sleep(EXIT_POLL_INTERVAL)
	}
	return
}

@(private = "file")
has_exited :: proc(slot: ^Process_Slot, status: ^c.int, ending: Ending) -> bool {
	sync.guard(&slot.mutex)
	info: posix.siginfo_t
	if posix.waitid(.P_PID, posix.id_t(slot.process), &info, {.EXITED, .NOHANG, .NOWAIT}) == 0 && info.si_signo == nil {
		return false
	}
	if ending != .Finished || is_process_cancelled(slot) {
		kill_process(slot.process)
	}
	posix.waitpid(slot.process, status, {})
	slot.is_running = false
	return true
}
