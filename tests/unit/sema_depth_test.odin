package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
CHAIN_LENGTH :: 3_000

@(private = "file")
answer_in_order :: proc(t: ^testing.T, code: string, questions, expected: []string, loc := #caller_location) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	testkit.write_file(directory, "main.odin", code)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	for request in 0 ..< 2 {
		file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
		for question, i in questions {
			start := strings.last_index(file.text, question)
			symbol := sema.symbol_at(&resolver.session, file, start)
			if !testing.expectf(t, symbol != nil, "request %d: %s means nothing", request, question, loc = loc) {
				continue
			}
			type := sema.text_of_type(&resolver.session, sema.type_of(&resolver.session, symbol))
			found := fmt.tprintf("%s %s", type, sema.text_of_value(symbol.value))
			testing.expectf(t, found == expected[i], "request %d: %s is %q, expected %q", request, question, found, expected[i], loc = loc)
		}
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
	}
}

@(private = "file")
chain_of_constants :: proc() -> string {
	code := strings.builder_make(context.temp_allocator)
	strings.write_string(&code, "package game\n\nLINK_0 :: 0\n")
	for i in 1 ..= CHAIN_LENGTH {
		fmt.sbprintf(&code, "LINK_%d :: LINK_%d + 1\n", i, i - 1)
	}
	fmt.sbprintf(&code, "main :: proc() {{\n\tlast := LINK_%d\n\tmiddle := LINK_1500\n\tfirst := LINK_0\n}}\n", CHAIN_LENGTH)
	return strings.to_string(code)
}

@(test)
long_chains_of_constants_resolve_from_either_end :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	last, middle := fmt.tprintf("LINK_%d", CHAIN_LENGTH), "LINK_1500"
	last_value, middle_value := fmt.tprintf("untyped integer %d", CHAIN_LENGTH), "untyped integer 1500"
	answer_in_order(t, chain_of_constants(), {last, middle}, {last_value, middle_value})
	answer_in_order(t, chain_of_constants(), {middle, last}, {middle_value, last_value})
}

@(test)
expressions_beyond_the_depth_limit_do_not_depend_on_the_order :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := fmt.tprintf("package game\n\nSHALLOW :: 2\nDEEP :: %sSHALLOW\nAFTER :: DEEP\n\nmain :: proc() {{\n\ta := AFTER\n\tb := DEEP\n\tc := SHALLOW\n}}\n", strings.repeat("~", 500))
	answer_in_order(t, code, {"DEEP", "AFTER", "SHALLOW"}, {"unknown ", "unknown ", "untyped integer 2"})
	answer_in_order(t, code, {"AFTER", "SHALLOW", "DEEP"}, {"unknown ", "untyped integer 2", "unknown "})
}

@(test)
deep_expressions_that_build_on_each_other_do_not_depend_on_the_order :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := strings.builder_make()
	strings.write_string(&code, "package game\n\nLINK_0 :: 2\n")
	for i in 1 ..= 9 {
		fmt.sbprintf(&code, "LINK_%d :: %sLINK_%d\n", i, strings.repeat("~", 90), i - 1)
	}
	strings.write_string(&code, "main :: proc() {\n\ta := LINK_9\n\tb := LINK_2\n}\n")
	answer_in_order(t, strings.to_string(code), {"LINK_9", "LINK_2"}, {"untyped integer 2", "untyped integer 2"})
	answer_in_order(t, strings.to_string(code), {"LINK_2", "LINK_9"}, {"untyped integer 2", "untyped integer 2"})
}
