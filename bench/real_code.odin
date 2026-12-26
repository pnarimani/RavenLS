package bench

import "core:fmt"
import "core:os"
import "core:strings"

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
	unix_code, _ := strings.replace_all(string(code), "\r\n", "\n")
	return unix_code
}
