package coroutine_warnings

import "../../../src/coroutines"
import "../../../src/lsp"
import "../../../src/request"

METHODS := []request.Method {
	request.method("test/coroutineWarnings", warnings, speed = .Slow),
}

@(private)
warnings :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Diagnostic {
	findings := coroutines.find(&ctx.resolver, ctx.file, coroutines.reach_of(ctx.view.index))
	shown := make([]lsp.Diagnostic, len(findings))
	for finding, i in findings {
		shown[i] = {range = request.range_of(ctx, ctx.file, finding.start, finding.end), source = "odin", message = finding.message}
	}
	return shown
}
