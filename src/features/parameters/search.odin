package parameters

import "../../callers"
import "../../refactor"
import "../../syntax"
import "core:odin/ast"

@(private)
Refactoring :: struct {
	using callers: callers.Callers,
	renamed_at:    int,
	has_skipped:   bool,
	added_lines:   int,
}

@(private)
is_received_as_text :: proc(r: ^Refactoring, work: ^callers.File_Work, call: callers.Found_Call) -> bool {
	callee := refactor.receives_code(work.session, work.file, call.path) or_return
	callers.refuse_declaration(r, work, call.call.pos.offset, received_reason(callee))
	return true
}

@(private)
call_list :: proc(code: string, call: ^ast.Call_Expr, arguments: []callers.Argument) -> List {
	spans := make([]Span, len(arguments))
	for argument, i in arguments {
		start, end := syntax.extent_of(argument.node)
		if argument.is_spread {
			start = call.ellipsis.pos.offset
		}
		spans[i] = {start, end}
	}
	return {code, call.open.offset, call.close.offset, spans}
}
