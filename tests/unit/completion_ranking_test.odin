package unit_tests

import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
expect_first :: proc(t: ^testing.T, code: string, expected: []string, declarations := "", imports := "", loc := #caller_location) {
	source := testkit.join_source("=== game/main.odin\npackage game\n\n", imports, "\nmain :: proc(input: []int) {\n\t", code, "\n}\n\n", declarations)
	client := testkit.start_indexed_server(t, source, loc = loc)
	defer testkit.stop_server(client, loc)
	expect_first_completions(client, source, expected, loc = loc)
}

@(test)
better_matches_beat_every_bonus :: proc(t: ^testing.T) {
	expect_first(t, "i := 1\n\tx := input[:i<|>]", {"i", "input"}, "INTERNAL_OVERFLOW_FLAG :: 1\n")
	expect_first(t, "error: Error = mem<|>", {"mem", "memory", ".Out_Of_Memory"}, "Error :: enum { None, Out_Of_Memory }\nmemory :: proc() {}\n", "import mem \"core:strings\"\n")
	expect_first(t, "size: int = to_l<|>", {"to_length", "the_other_length"}, "to_length :: proc() -> string { return \"\" }\nthe_other_length :: 1\n")
	expect_first(t, "heal<|>", {"heal", "heal_all", "self_heal", "has_really_easy_answer_later"}, "heal_all :: proc() {}\nself_heal :: proc() {}\n@(deprecated=\"\") heal :: proc() {}\nhas_really_easy_answer_later :: proc() {}\n")
	expect_first(t, "len<|>", {"len", "Len"}, "Len :: struct {}\n")
}

@(test)
packages_in_use_come_before_those_that_need_an_import :: proc(t: ^testing.T) {
	libraries := `
=== arm32/arm32.odin
package arm32

report_error :: proc() {}
=== log/log.odin
package log

report_error :: proc() {}
report_errors :: proc() {}
=== log/_internal/internal.odin
package internal

report_error :: proc() {}
=== log/tests/tests.odin
package tests

report_error :: proc() {}
=== log/generated/generated.odin
package generated

report_error :: proc() {}
=== log/example/example.odin
package example

report_error :: proc() {}
`
	expect_first(t, "report_error<|>", {"log.report_error", "log.report_errors", "arm32.report_error"}, libraries, "import \"../log\"\n")
	expect_first(t, "report_err<|>", {"arm32.report_error", "log.report_error", "log.report_errors"}, libraries)
	expect_first(t, "report_error<|>", {"log.report_error", "report_error_now", "log.report_errors", "arm32.report_error"}, strings.concatenate({"report_error_now :: proc() {}\n", libraries}, context.temp_allocator), "import \"../log\"\n")
}

@(test)
common_words_of_the_language_are_within_reach :: proc(t: ^testing.T) {
	expect_first(t, "re<|>", {"return"}, "read :: proc() {}\nregion := 1\n")
	expect_first(t, "def<|>", {"defer"}, "default := 1\n")
	expect_first(t, "x := typ<|>", {"typeid", "type_of"})
}

@(test)
a_list_says_whether_more_letters_can_add_to_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expect_list :: proc(t: ^testing.T, code: string, is_complete: bool, declarations := "", loc := #caller_location) {
		source := testkit.join_source("=== main.odin\npackage main\n\nmain :: proc() {\n\t", code, "\n}\n\nEntity :: struct { health: int }\n", declarations)
		client := testkit.start_indexed_server(t, source, loc = loc)
		defer testkit.stop_server(client, loc)
		expect_completion_list(client, source, is_complete, loc)
	}
	many :: proc(name: string, count: int, folder: string) -> string {
		declarations := strings.builder_make()
		if folder != "" {
			fmt.sbprintf(&declarations, "=== %s/%s.odin\npackage %s\n\n", folder, folder, folder)
		}
		for i in 0 ..< count {
			fmt.sbprintf(&declarations, "%s_%d :: 1\n", name, i)
		}
		return strings.to_string(declarations)
	}
	expect_list(t, "<|>", false)
	expect_list(t, "x := <|>", false)
	expect_list(t, "x: <|>", false)
	expect_list(t, "xyz<|>", true)
	expect_list(t, "entity: Entity\n\tentity.<|>", true)
	expect_list(t, "xyz<|>", true, many("xyz", 199, "other"))
	expect_list(t, "xyz<|>", false, many("xyz", 200, "other"))
	expect_list(t, "xyz<|>", true, many("xyz", 1_000, ""))
	expect_list(t, "xyz<|>", false, many("xyz", 1_001, ""))
}

@(test)
many_names_of_this_package_hide_no_other_package :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	declarations := strings.builder_make()
	for i in 0 ..< 300 {
		fmt.sbprintf(&declarations, "read_entire_%d :: proc() {{}}\n", i)
	}
	strings.write_string(&declarations, "=== files/files.odin\npackage files\n\nread_entire_file :: proc() {}\n")
	source := testkit.join_source("=== game/main.odin\npackage game\n\nmain :: proc() {\n\tread_entire<|>\n}\n\n", strings.to_string(declarations))
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"files.read_entire_file"})
}

@(test)
equal_names_come_from_the_nearest_package_first :: proc(t: ^testing.T) {
	libraries := `
=== math/big/big.odin
package big

to_upper :: proc() {}
=== text/text.odin
package text

to_upper :: proc() {}
`
	expect_first(t, "to_upper<|>", {"text.to_upper", "big.to_upper", "strings.to_upper"}, libraries)
}

@(test)
imports_that_give_the_expected_type_come_first :: proc(t: ^testing.T) {
	libraries := `
=== a/a.odin
package a

to_length :: proc() -> string { return "" }
=== b/b.odin
package b

to_length :: proc() -> int { return 1 }
`
	expect_first(t, "x: int = to_len<|>", {"b.to_length", "a.to_length"}, libraries)
	expect_first(t, "x: string = to_len<|>", {"a.to_length", "b.to_length"}, libraries)
}
