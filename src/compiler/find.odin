package compiler

import "../trace"
import "../workspace"
import "core:os"
import "core:strings"
import "core:time"

CHECK_LIMITS :: Process_Limits{2 * time.Minute, 64 << 20}
@(private = "file")
HELP_LIMITS :: Process_Limits{20 * time.Second, 4 << 20}

Compiler :: struct {
	path:      string,
	stamp:     workspace.Stamp,
	abilities: Abilities,
}

find :: proc(compiler: ^Compiler, settings: ^workspace.Settings, slot: ^Process_Slot, allocator := context.allocator) -> Maybe(Failure) {
	trace.zone("compiler: find")
	path := path_of(settings)
	stamp, exists := workspace.stamp_of(path)
	if path == "" || !exists {
		compiler.stamp = {}
		return .Missing
	}
	if compiler.path != path || compiler.stamp != stamp {
		help := run_program(slot, {command = {path, "help", "check"}, odin_root = settings.odin_root}, HELP_LIMITS, context.temp_allocator)
		if help.ending != .Finished {
			return .Missing if help.ending == .Not_Started else .Timed_Out
		}
		delete(compiler.path, allocator)
		compiler^ = {strings.clone(path, allocator), stamp, abilities_in(help.output)}
	}
	return nil if .Json_Errors in compiler.abilities else .Too_Old
}

@(private = "file")
path_of :: proc(settings: ^workspace.Settings) -> string {
	NAME :: "odin.exe" when ODIN_OS == .Windows else "odin"
	if settings.odin_root == "" {
		return ""
	}
	path, _ := os.join_path({settings.odin_root, NAME}, context.temp_allocator)
	if os.is_file(path) {
		return path
	}
	directories, _ := os.split_path_list(os.get_env("PATH", context.temp_allocator), context.temp_allocator)
	for directory in directories {
		path, _ = os.join_path({directory, NAME}, context.temp_allocator)
		if os.is_file(path) {
			return path
		}
	}
	return ""
}
