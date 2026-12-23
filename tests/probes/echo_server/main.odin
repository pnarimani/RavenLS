package echo_server

import "../../../src/lsp"
import "../../../src/request"
import "../../../src/server"
import "../../../src/services"
import "../index_methods"
import "core:os"

FEATURES := []request.Feature{{methods = METHODS}, {methods = index_methods.METHODS}}

METHODS := []request.Method{request.method("test/readDocument", read_document)}

read_document :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	return ctx.file.text
}

main :: proc() {
	os.exit(server.run_stdio(FEATURES, services.ALL))
}
