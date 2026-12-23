package bench

import "../src/arenas"
import "../src/lsp"
import "../src/request"
import "../src/server"
import "../src/syntax"
import "../src/text"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

LINE_COUNT :: 5_000
TYPED_AFTER :: "parse_file :: proc(p: ^Parser, file: ^ast.File) -> bool {\n"

real_code :: proc() -> string {
	parser_code := read_library_file("core/odin/parser/parser.odin")
	format_code := read_library_file("core/fmt/fmt.odin")
	missing := LINE_COUNT - strings.count(parser_code, "\n")
	first_declaration := strings.index(format_code, "\nInfo :: struct")
	rest := format_code[first_declaration + 1:]
	end := 0
	for _ in 0 ..< missing {
		end += strings.index_byte(rest[end:], '\n') + 1
	}
	return strings.concatenate({parser_code, rest[:end]})
}

read_library_file :: proc(path: string) -> string {
	full_path, _ := os.join_path({ODIN_ROOT, path}, context.allocator)
	code, error := os.read_entire_file(full_path, context.allocator)
	fmt.assertf(error == nil, "could not read %s: %v", full_path, error)
	return string(code)
}

reparse_after_keystroke :: proc(recorder: ^Recorder) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	buffer: text.Buffer
	text.set_content(&buffer, real_code())
	fmt.assertf(len(buffer.lines) == LINE_COUNT + 1, "the benchmark file has %d lines", len(buffer.lines) - 1)
	cursor := strings.index(text.content(buffer), TYPED_AFTER) + len(TYPED_AFTER)

	for version := 0; next_sample(recorder); version += 1 {
		begin(recorder)
		if version % 2 == 0 {
			text.replace(&buffer, cursor, cursor, "x")
		} else {
			text.replace(&buffer, cursor, cursor + 1, "")
		}
		file := syntax.create_from_buffer(&pool, "bench.odin", version, buffer)
		recorder.is_failed ||= len(syntax.tree(file).decls) < 100
		syntax.release(file)
		end(recorder)
	}
}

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
	running := server.start({features, nil, 8, {&answered, count_answer}})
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
