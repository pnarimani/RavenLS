package request

import "../lsp"
import "core:strings"

find_solved :: proc(ctx: ^Context, params: lsp.Code_Action_Params, problem: string, start, end: int) -> []lsp.Diagnostic {
	solved := make([dynamic]lsp.Diagnostic)
	for diagnostic in params.ctx.diagnostics {
		place := strings.index(diagnostic.message, problem)
		if place < 0 || continues_word(diagnostic.message[place + len(problem):]) {
			continue
		}
		if offset_at(ctx, diagnostic.range.start) <= end && start <= offset_at(ctx, diagnostic.range.end) {
			append(&solved, diagnostic)
		}
	}
	return solved[:]
}

@(private = "file")
continues_word :: proc(rest: string) -> bool {
	if rest == "" {
		return false
	}
	switch rest[0] {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return true
	}
	return false
}
