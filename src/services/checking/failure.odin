package checking

import "../../cancellation"
import "../../lsp"
import "../../service"
import "core:fmt"
import "core:strings"

Failure :: enum {
	Missing,
	Too_Old,
	No_Overlay,
	No_Temporary_Directory,
	Crashed,
	Timed_Out,
	Flooded,
	Unreadable,
	Rejected,
	Ignored_Flags,
}

failure_message :: proc(failure: Failure, detail := "", allocator := context.temp_allocator) -> string {
	line, _, _ := strings.partition(strings.trim_space(detail), "\n")
	switch failure {
	case .Missing:
		return "The Odin compiler was not found, so only syntax errors are shown. Put odin on the PATH, or set \"odin_root\" in ravenls.json."
	case .Too_Old:
		return "This Odin compiler is too old to report its errors to an editor, so only syntax errors are shown. Please update Odin."
	case .No_Overlay:
		return "This Odin compiler is too old to check unsaved code, so compiler errors are updated when you save."
	case .No_Temporary_Directory:
		return "The temporary directory is not writable, so compiler errors are updated when you save."
	case .Crashed:
		return "The Odin compiler crashed, so its errors may be out of date until the next change."
	case .Timed_Out:
		return "The Odin compiler took too long and was stopped, so its errors may be out of date until the next change."
	case .Flooded:
		return "The Odin compiler reported too many errors to show. Please lower -max-error-count in ravenls.json."
	case .Unreadable:
		return fmt.aprintf("The Odin compiler answered something unexpected: %s", line if line != "" else "nothing at all", allocator = allocator)
	case .Rejected:
		return fmt.aprintf("The Odin compiler refused to check your code: %s", line, allocator = allocator)
	case .Ignored_Flags:
		return fmt.aprintf("These check_flags in ravenls.json do not work in an editor and are ignored: %s", line, allocator = allocator)
	}
	return ""
}

@(private)
show_failure :: proc(runner: ^Runner, failure: Failure, detail := "", is_of_a_profile := false) {
	shown := &runner.shown_for_profiles if is_of_a_profile else &runner.shown_failures
	if failure not_in shown^ && !cancellation.is_cancelled(&runner.checking.stop) {
		shown^ += {failure}
		type := lsp.Message_Type.Warning
		service.notify(runner.checking.host, "window/showMessage", lsp.Show_Message_Params{type, failure_message(failure, detail)})
	}
}
