package syntax

import "core:odin/ast"

is_closed :: proc(call: ^ast.Call_Expr, text: string) -> bool {
	close := call.close.offset
	return close > call.open.offset && close < len(text) && text[close] == ')'
}
