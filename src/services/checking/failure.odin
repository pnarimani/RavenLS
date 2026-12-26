package checking

import "../../cancellation"
import "../../compiler"
import "../../lsp"
import "../../service"

@(private)
show_failure :: proc(runner: ^Runner, failure: compiler.Failure, detail := "") {
	if failure not_in runner.shown_failures && !cancellation.is_cancelled(&runner.checking.stop) {
		runner.shown_failures += {failure}
		type := lsp.Message_Type.Warning
		service.notify(runner.checking.host, "window/showMessage", lsp.Show_Message_Params{type, compiler.failure_message(failure, detail)})
	}
}
