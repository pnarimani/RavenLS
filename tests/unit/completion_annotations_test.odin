package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
expect_at_top :: proc(t: ^testing.T, code: string, includes: []string, excludes: []string = nil, loc := #caller_location) {
	expect_completions(t, testkit.join_source("package game\n\nstop :: proc() {}\ncount := 1\n\n", code, "\n"), includes, excludes, loc = loc)
}

@(private = "file")
expect_inside :: proc(t: ^testing.T, code: string, includes: []string, excludes: []string = nil, loc := #caller_location) {
	expect_completions(t, testkit.join_source("package game\n\nmain :: proc(values: []int) {\n\t", code, "\n}\n"), includes, excludes, loc = loc)
}

@(test)
attributes_fit_the_declaration_below :: proc(t: ^testing.T) {
	expect_at_top(t, "@(<|>)\nheal :: proc() {}", {"private", "deprecated", "deferred_none", "test", "link_name", "cold", "disabled"}, {"static", "objc_class", "builtin", "count", "require_results", "init", "fini"})
	expect_at_top(t, "@<|>\nheal :: proc() {}", {"private", "test"}, {"static"})
	expect_at_top(t, "@(\n\t<|>\n)\nheal :: proc() {}", {"private", "test"}, {"static"})
	expect_at_top(t, "@(<|>\nheal :: proc() {}", {"private", "test"}, {"static"})
	expect_at_top(t, "@(<|>)\n// Heals.\n@(require_results)\nheal :: #force_inline proc() {}", {"private", "test"}, {"static", "require_results"})
	expect_at_top(t, "@(<|>)\nspeed: f32", {"private", "thread_local", "rodata", "export", "align"}, {"test", "deprecated"})
	expect_at_top(t, "@(<|>)\nspeed := 1", {"align", "rodata"}, {"test", "static", "thread_local"})
	expect_at_top(t, "@(<|>)\nEntity :: struct {}", {"private", "objc_class"}, {"test", "static", "objc_implement"})
	expect_at_top(t, "@(objc_class=\"X\", <|>)\nEntity :: struct {}", {"objc_implement"}, {"objc_class"})
	expect_at_top(t, "@(<|>)\nLIMIT :: 3", {"private"}, {"test", "static", "link_name"})
	expect_at_top(t, "@(<|>)\nboth :: proc{stop}", {"private"}, {"test", "link_name", "require_results"})
	expect_at_top(t, "answer :: proc() -> int { return 1 }\n@(<|>)\nboth :: proc{stop, answer}", {"private", "require_results"}, {"test", "link_name"})
	expect_at_top(t, "@(<|>)\nforeign lib {}", {"link_prefix", "default_calling_convention"}, {"test", "static"})
	expect_at_top(t, "@(<|>)\nforeign import lib \"system:c\"", {"extra_linker_flags", "require"}, {"test", "link_prefix"})
	expect_at_top(t, "@(<|>)", {"private", "test", "static", "objc_class", "align"})
	expect_at_top(t, "@(pri<|>", {"private"}, {"test"})
	expect_inside(t, "@(<|>)\n\tcount := 1", {"static", "thread_local", "align"}, {"private", "export", "rodata"})
}

@(test)
attributes_are_offered_once :: proc(t: ^testing.T) {
	expect_at_top(t, "@(test, <|>)\nheal :: proc() {}", {"cold", "deprecated"}, {"test", "private"})
	expect_at_top(t, "@(private=\"file\", <|>)\nheal :: proc() {}", {"cold"}, {"test", "private"})
}

@(test)
attributes_offer_their_values :: proc(t: ^testing.T) {
	expect_at_top(t, "@(private=\"<|>\")\nheal :: proc() {}", {"file", "package"}, {"private"})
	expect_at_top(t, "@(private=\"<|>\nheal :: proc() {}", {"file", "package"})
	expect_at_top(t, "@(linkage=\"we<|>\")\nheal :: proc() {}", {"weak"}, {"strong"})
	expect_at_top(t, "@(optimization_mode=\"<|>\")\nheal :: proc() {}", {"none", "favor_size"}, {"size"})
	expect_at_top(t, "@(default_calling_convention=\"<|>\")\nforeign lib {}", {"c", "odin"})
	expect_at_top(t, "@(deferred_none=<|>)\nheal :: proc() {}", {"stop"}, {"count", "context"})
	expect_no_completions(t, "package game\n\n@(link_name=\"<|>\")\nheal :: proc() {}\n")
}

@(test)
calling_conventions_follow_proc :: proc(t: ^testing.T) {
	expect_at_top(t, "heal :: proc \"<|>\" () {}", {"c", "contextless", "odin", "stdcall", "none", "preserve/none"}, {"proc"})
	expect_at_top(t, "heal :: proc \"<|>", {"c", "contextless"})
	expect_at_top(t, "heal :: proc \"con<|>", {"contextless"}, {"odin"})
	expect_no_completions(t, "package game\n\nname :: \"<|>\"\n")
	expect_completion_edit(t, "contextless", `
 package game
 
-heal :: proc "con<|>x" () {}
+heal :: proc "contextless" () {}
`)
	expect_completion_edit(t, "preserve/most", `
 package game
 
-heal :: proc "preserve/m<|>" () {}
+heal :: proc "preserve/most" () {}
`)
}

@(test)
directives_are_offered_where_they_can_stand :: proc(t: ^testing.T) {
	expect_at_top(t, "#<|>", {"assert", "panic"}, {"partial", "soa", "packed"})
	expect_inside(t, "#<|>", {"partial", "assert", "no_bounds_check", "unroll", "reverse"}, {"packed", "optional_ok"})
	expect_inside(t, "#par<|>", {"partial"}, {"assert"})
	expect_inside(t, "x := #<|>", {"load", "config", "file", "directory", "line", "location", "defined", "force_inline"}, {"partial", "packed", "optional_ok"})
	expect_inside(t, "x := len(#<|>)", {"load", "config"}, {"partial"})
	expect_inside(t, "x: #<|>", {"soa", "simd", "type", "row_major", "unroll", "reverse", "partial"}, {"load", "assert"})
	expect_at_top(t, "Entity :: struct #<|> {}", {"packed", "raw_union", "align"}, {"no_nil", "load", "no_copy"})
	expect_at_top(t, "Entity :: struct #packed #<|> {}", {"align"}, {"packed", "load"})
	expect_at_top(t, "Entity :: struct #align(4) #<|> {}", {"packed"}, {"align"})
	expect_at_top(t, "Shape :: union #<|> {}", {"no_nil", "shared_nil", "align"}, {"packed"})
	expect_at_top(t, "heal :: #<|>", {"force_inline", "force_no_inline", "type", "load", "config"}, {"packed", "partial"})
	expect_at_top(t, "heal :: proc(#<|>", {"any_int", "no_alias", "by_ptr", "c_vararg"}, {"load", "packed"})
	expect_at_top(t, "heal :: proc(loc := #<|>)", {"caller_location", "caller_expression"}, {"any_int"})
	expect_at_top(t, "heal :: proc() -> (int, bool) #<|>", {"optional_ok", "optional_allocator_error", "no_bounds_check"}, {"packed", "load"})
	expect_at_top(t, "heal := #<|>", {"force_inline"}, {"bounds_check", "no_bounds_check"})
	expect_at_top(t, "heal :: proc() -> int #<|> {}", {"no_bounds_check"}, {"load"})
	expect_at_top(t, "Entity :: struct {\n\t#<|>\n}", {"subtype"}, {"load"})
}

@(test)
assembly_directives_are_offered_in_the_template_header :: proc(t: ^testing.T) {
	expect_at_top(t, "sum :: asm(a: u64) -> (b: u64) [ #<|> ] { mov b, a }", {"align_stack", "clobber", "preserve", "pure", "volatile"}, {"partial", "load", "packed"})
	expect_at_top(t, "sum :: asm(a: u64) [ #volatile, #<|> ] { mov b, a }", {"align_stack", "clobber", "preserve", "pure"}, {"volatile", "partial"})
	expect_at_top(t, "sum :: asm(a: u64) [\n\t#<|>\n] { mov b, a }", {"align_stack", "clobber", "preserve", "pure", "volatile"}, {"partial", "load"})
}

@(test)
file_tags_are_offered_above_the_package :: proc(t: ^testing.T) {
	expect_completions(t, "#<|>\npackage game\n", {"+build", "+feature", "+private", "+vet"}, {"assert"})
	expect_completions(t, "#+<|>\npackage game\n", {"build", "feature", "private", "vet", "lazy", "test"}, {"assert"})
	expect_completions(t, "#+bu<|>\npackage game\n", {"build"}, {"vet"})
	expect_completions(t, "#+build <|>\npackage game\n", {"windows", "darwin", "linux", "amd64", "wasm32", "ignore"}, {"unknown", "build"})
	expect_completions(t, "#+build linux, !dar<|>\npackage game\n", {"darwin"}, {"linux"})
	expect_completions(t, "#+feature <|>\npackage game\n", {"dynamic-literals", "using-stmt"}, {"windows"})
	expect_completions(t, "#+vet !un<|>\npackage game\n", {"unused", "unused-imports"}, {"shadowing"})
	expect_completions(t, "#+private <|>\npackage game\n", {"file", "package"})
	expect_no_completions(t, "#+build-project-name <|>\npackage game\n")
	expect_completion_edit(t, "unused-imports", `
-#+vet unused-im<|>x
+#+vet unused-imports
 package game
`)
}

@(test)
typed_characters_only_open_the_list_they_belong_to :: proc(t: ^testing.T) {
	code := "package game\n\nEntity :: struct { health: int }\n\nmain :: proc(entity: Entity) {\n\t"
	expect_completions(t, testkit.join_source(code, "entity.<|>\n}\n"), {"health"}, typed = ".")
	expect_completions(t, testkit.join_source(code, "#<|>\n}\n"), {"partial"}, typed = "#")
	expect_completions(t, testkit.join_source(code, "f :: proc \"<|>\n}\n"), {"c"}, typed = "\"")
	expect_no_completions(t, testkit.join_source(code, "if entity.health ><|>\n}\n"), typed = ">")
	expect_no_completions(t, testkit.join_source(code, "x := \"a\"<|>\n}\n"), typed = "\"")
	expect_no_completions(t, testkit.join_source(code, "x :<|>\n}\n"), typed = ":")
	expect_no_completions(t, testkit.join_source(code, "for i in 0..<|>\n}\n"), typed = ".")
}

@(test)
what_already_follows_is_not_inserted_again :: proc(t: ^testing.T) {
	expect_changed :: proc(t: ^testing.T, accept, before, after: string, loc := #caller_location) {
		for support in ([]lsp.Completion_Item_Support{{snippets = true}, {}}) {
			editor := testkit.start_editor(t, support, loc)
			defer testkit.stop_server(editor, loc)
			expect_completion_edit(editor, accept, testkit.join_source("\n package game\n \n-", before, "\n+", after, "\n"), loc)
		}
	}
	expect_changed(t, "config", "LIMIT :: #conf<|>(A, 1)", "LIMIT :: #config(A, 1)")
	expect_changed(t, "load", "DATA :: #loa<|>(\"x\")", "DATA :: #load(\"x\")")
	expect_changed(t, "align", "T :: struct #ali<|>(8) {}", "T :: struct #align(8) {}")
	expect_changed(t, "panic", "#pa<|>nic(\"x\")", "#panic(\"x\")")
	expect_changed(t, "link_name", "@(link_na<|>=\"hello\") heal :: proc() {}", "@(link_name=\"hello\") heal :: proc() {}")
	expect_changed(t, "link_name", "@(link_na<|> = \"hello\") heal :: proc() {}", "@(link_name = \"hello\") heal :: proc() {}")
}

@(test)
attributes_with_a_value_ask_for_it :: proc(t: ^testing.T) {
	for name in ([]string{"synchronizes", "synchronizes_shared", "futex"}) {
		editor := testkit.start_editor(t, {snippets = true})
		defer testkit.stop_server(editor)
		expect_completion_edit(editor, name, testkit.join_source("\n package game\n \n-@(", name[:3], "<|>) heal :: proc() {}\n+@(", name, "=$1) heal :: proc() {}\n"))
	}
}

@(test)
attributes_fit_local_declarations :: proc(t: ^testing.T) {
	expect_inside(t, "@(<|>)\n\tlocal :: proc() {}", {"deferred_none", "cold"}, {"require_results", "static", "thread_local", "private", "test", "init"})
	expect_inside(t, "@(<|>)\n\tforeign lib {}", {"default_calling_convention", "link_prefix"}, {"static"})
	expect_inside(t, "@(<|>)\n\tT :: struct {}", {"tag", "deprecated", "objc_class", "objc_superclass", "raddbg_type_view"}, {"private", "static", "thread_local", "test", "align"})
	expect_inside(t, "@(<|>)\n\tC :: 1", {"tag"}, {"private", "deprecated", "static", "thread_local", "align", "rodata"})
	expect_inside(t, "@(<|>)\n\tx := 1", {"static", "thread_local", "align"}, {"rodata", "private", "export"})
	expect_inside(t, "@(static, <|>)\n\tx := 1", {"rodata", "align"}, {"static", "thread_local"})
	expect_inside(t, "@(thread_local, <|>)\n\tx := 1", {"align"}, {"static", "rodata"})
}

@(test)
attributes_follow_unfinished_and_aliased_declarations :: proc(t: ^testing.T) {
	expect_at_top(t, "@(<|>)\nf ::", {"private", "deprecated", "require_results", "objc_class", "export", "link_name", "align", "thread_local"}, {"static"})
	expect_completions(t, "package game\n\nBase :: struct {}\n\n@(<|>)\nT :: Base\n", {"deprecated", "objc_class", "objc_superclass", "objc_ivar", "raddbg_type_view", "private", "tag"}, {"thread_local", "rodata", "export", "link_name", "static", "test"})
	expect_completions(t, "package game\n\n@(<|>)\nT :: int\n", {"deprecated", "objc_class", "private", "tag"}, {"thread_local", "rodata", "export", "link_name"})
}

@(test)
attributes_exclude_declarations_they_cannot_apply_to :: proc(t: ^testing.T) {
	expect_at_top(t, "@(<|>)\nc: int : 1", {"private", "tag"}, {"thread_local", "rodata", "export", "require", "link_name", "align", "deprecated", "static"})
	expect_at_top(t, "@(<|>)\nheal :: proc() -> int { return 1 }", {"require_results", "export"}, {"disabled", "init", "fini"})
	expect_at_top(t, "@(<|>)\nheal :: proc \"contextless\" () {}", {"init", "fini", "disabled"}, {"require_results"})
	expect_completions(t, "package game\n\nforeign {\n\t@(<|>)\n\tf :: proc() ---\n}\n", {"private", "deprecated", "cold", "link_name", "no_sanitize_address", "require", "test", "disabled"}, {"export", "no_instrumentation", "default_calling_convention", "static", "align", "require_results"})
	expect_completions(t, "package game\n\nforeign {\n\t@(<|>)\n\tf :: proc() -> int ---\n}\n", {"require_results", "cold"}, {"export", "no_instrumentation"})
}

@(test)
alignment_asks_for_its_value :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "align", `
 package game
 
-@(al<|>)
+@(align=$1)
 x: int
`)
}

@(private = "file")
TYPES_AND_VALUES :: `package game

Color :: struct { r, g: u8 }
Pool :: struct($T: typeid) { values: []T }
red: Color
`

@(test)
typed_constants_take_only_the_attributes_of_constants :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	constants := []string{"RED :: Color{1, 0}", "LIMIT :: i64(5)", "SIZES :: [2]int{1, 2}", "PAIR :: struct{x: int}{1}", "NONE :: Unknown{}", "SIZE :: size_of(Color)"}
	for constant in constants {
		expect_completions(t, strings.concatenate({TYPES_AND_VALUES, "@(<|>)\n", constant, "\n"}), {"private", "tag"}, {"deprecated", "objc_class", "raddbg_type_view"})
		expect_no_completions(t, strings.concatenate({TYPES_AND_VALUES, "@(dep<|>\n", constant, "\n"}))
		expect_completions(t, strings.concatenate({TYPES_AND_VALUES, "@<|>\n", constant, "\n"}), {"private"}, {"deprecated"})
		expect_completions(t, strings.concatenate({TYPES_AND_VALUES, "main :: proc() {\n\t@(<|>)\n\t", constant, "\n}\n"}), {"tag"}, {"deprecated", "objc_class"})
	}
}

@(test)
names_for_types_keep_the_attributes_of_types :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	types := []string{"T :: Color", "T :: Pool(int)", "T :: type_of(red)", "T :: [2]int", "T :: struct{x: int}", "T :: Unknown(int)"}
	for type in types {
		expect_completions(t, strings.concatenate({TYPES_AND_VALUES, "@(<|>)\n", type, "\n"}), {"deprecated", "objc_class"})
	}
}

@(test)
attributes_of_procedures_are_offered_above_an_unfinished_signature :: proc(t: ^testing.T) {
	expect_at_top(t, "@(<|>)\nheal :: proc() -> int", {"require_results", "cold", "test"}, {"objc_class"})
	expect_at_top(t, "@(<|>)\nheal :: proc()", {"disabled", "cold"}, {"objc_class"})
}

@(test)
diverging_procedures_count_as_having_no_results :: proc(t: ^testing.T) {
	expect_at_top(t, "@(<|>)\ndie :: proc() -> ! { for {} }", {"disabled", "cold"}, {"require_results"})
	expect_at_top(t, "@<|>\ndie :: proc(code: int) -> ! { for {} }", {"disabled"}, {"require_results"})
	expect_at_top(t, "@(<|>)\ndie :: proc() -> !", {"disabled"}, {"require_results"})
	expect_at_top(t, "@(<|>)\ndie :: proc \"contextless\" () -> ! { for {} }", {"disabled", "init", "fini"}, {"require_results"})
	expect_completions(t, "package game\n\nforeign {\n\t@(<|>)\n\tdie :: proc() -> ! ---\n}\n", {"cold"}, {"require_results"})
	expect_inside(t, "@(<|>)\n\tdie :: proc() -> ! { for {} }", {"cold"}, {"require_results"})
}

@(test)
a_file_tag_is_completed_after_a_space :: proc(t: ^testing.T) {
	expect_completions(t, "#+ <|>\npackage game\n", {"build", "feature", "vet"})
	expect_completions(t, "#+\t<|>\npackage game\n", {"build"})
	expect_completions(t, "#+ <|>linux\npackage game\n", {"build"})
}

@(test)
nothing_is_offered_inside_the_start_of_a_file_tag :: proc(t: ^testing.T) {
	expect_no_completions(t, "#<|>+build linux\npackage game\n")
	expect_no_completions(t, "#<|>+\npackage game\n")
}
