package bench

Place :: struct {
	path, code, name: string,
}

PROJECT :: "be9d4cebda8ba53b8dc51e574dcb908ae41ac418"
LARGEST_FILE :: "src/syntax/parser/parser.odin"

HOVERED := []Place {
	{"tests/unit/syntax_test.odin", `expect_ident(t, "package game`, "t,"},
	{"tests/unit/refactor_plan_test.odin", "\t\t\trefactor.finish_text(&text)", "refactor"},
	{"tests/unit/index_exported_test.odin", "\tdefer syntax.release(file)", "release"},
}

DEFINED := []Place {
	{LARGEST_FILE, "comments.list = copy_exactly(list)", "copy_exactly"},
	{LARGEST_FILE, "range_stmt := new_node(p, ast.Range_Stmt, tok.pos, body)", "p,"},
	{"tests/unit/syntax_test.odin", `return strings.trim_prefix(kind, "^")`, "kind"},
}

IN_LARGE_LIBRARY := Place{"src/services/checking/directory_windows.odin", "exit_code: windows.DWORD", "DWORD"}

LIT := []Place {
	{"tests/unit/drives_windows_test.odin", "if !os.is_directory(shared) {", "os"},
	{"tests/testkit/links_windows.odin", "windows.utf8_to_wstring(stored), flags)", "stored"},
	{"src/server/signals_windows.odin", "return {reader = os.to_reader(os.stdin)", "os"},
}

TYPED := []Place {
	{path = LARGEST_FILE, code = "range_stmt := new_node(p, ast.Range_Stmt, tok.pos, body)"},
	{path = "tests/unit/compiler_graph_test.odin", code = "arenas.destroy(&trial.listings)"},
	{path = "tests/unit/completion_methods_test.odin", code = "expect_completion_edit(client, accept, diff, loc)"},
	{path = "tests/unit/index_kit.odin", code = "strings.write_string(&builder, native_token(text[start:i]))"},
	{path = "tests/unit/outline_test.odin", code = "name := declaration.names[0]"},
}

TYPED_FOR_ANOTHER_PLATFORM := []Place {
	{path = "tests/unit/drives_windows_test.odin", code = "context.allocator = context.temp_allocator"},
	{path = "tests/unit/drives_windows_test.odin", code = "defer testkit.disconnect(client)"},
	{path = "src/compiler/process_other.odin", code = "slot.is_running = true"},
	{path = "src/server/signals_windows.odin", code = "CancelSynchronousIo(reading.win32_thread)"},
}

MISTAKEN := Place {
	path = "tests/unit/workspace_test.odin",
	code = "open_project(t, &project, \"package game\\n\")",
}

SEARCHED := []string{"rf", "ic", "gt", "rd", "re"}

RARELY_USED := Place{"src/machine/memory.odin", "\npressure_of :: proc(", "pressure_of"}
MOST_USED := Place{"src/syntax/file.odin", "\nFile :: struct {", "File"}
MOST_USED_FILES :: 100
