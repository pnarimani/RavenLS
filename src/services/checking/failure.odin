package checking

import "../../cancellation"
import "../../compiler"
import "../../lsp"
import "../../service"

@(private)
show_failure :: proc(runner: ^Runner, failure: compiler.Failure, detail := "", is_of_a_profile := false) {
	shown := &runner.shown_for_profiles if is_of_a_profile else &runner.shown_failures
	if failure not_in shown^ && !cancellation.is_cancelled(&runner.checking.stop) {
		shown^ += {failure}
		type := lsp.Message_Type.Warning
		service.notify(runner.checking.host, "window/showMessage", lsp.Show_Message_Params{type, compiler.failure_message(failure, detail)})
	}
}
