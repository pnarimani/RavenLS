package bench

import "../src/lsp"
import "../src/request"
import "../src/server"
import "../src/syntax"
import "core:strings"
import "core:sync"
import "core:time"

EDIT_TO_ANSWER :: Benchmark{"edit to answer through the server", Latency{3 * time.Millisecond, 2_000, edit_to_answer}}

edit_to_answer :: proc(recorder: ^Recorder) {
	URI :: "file:///bench.odin"

	count_declarations :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> int {
		return len(syntax.tree(ctx.file).decls)
	}

	methods := []request.Method{request.method("bench/countDeclarations", count_declarations)}
	features := []request.Feature{{methods = methods}}
	answered: sync.Sema
	count_answer :: proc(data: rawptr, body: string) {
		sync.post((^sync.Sema)(data))
	}
	running := server.start({features, nil, 8, {&answered, count_answer}, simulated_machine()})
	defer server.finish(running)

	code := real_code()
	before_cursor := code[:strings.index(code, TYPED_AFTER) + len(TYPED_AFTER)]
	line := u32(strings.count(before_cursor, "\n"))
	server.post(running, lsp.encode_request(i64(0), "initialize", struct {}{}))
	recorder.is_failed ||= !sync.wait_with_timeout(&answered, 5 * time.Second)
	server.post(running, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{URI, "odin", 0, code}}))

	for version := 1; next_sample(recorder); version += 1 {
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{{line, 0}, {line, 0 if is_insertion else 1}},
			text  = "x" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{URI, version}, {change}}, context.temp_allocator)
		question := lsp.encode_request(i64(version), "bench/countDeclarations", lsp.Text_Document_Params{{URI}}, context.temp_allocator)
		begin(recorder)
		server.post(running, edit)
		server.post(running, question)
		recorder.is_failed ||= !sync.wait_with_timeout(&answered, 5 * time.Second)
		end(recorder)
		free_all(context.temp_allocator)
	}
}
