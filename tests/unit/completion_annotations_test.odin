package unit_tests

import "../testkit"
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
	expect_at_top(t, "@(<|>)\nheal :: proc() {}", {"private", "deprecated", "require_results", "deferred_none", "test", "link_name"}, {"static", "objc_class", "builtin", "count"})
	expect_at_top(t, "@<|>\nheal :: proc() {}", {"private", "test"}, {"static"})
	expect_at_top(t, "@(\n\t<|>\n)\nheal :: proc() {}", {"private", "test"}, {"static"})
	expect_at_top(t, "@(<|>\nheal :: proc() {}", {"private", "test"}, {"static"})
	expect_at_top(t, "@(<|>)\n// Heals.\n@(require_results)\nheal :: #force_inline proc() {}", {"private", "test"}, {"static"})
	expect_at_top(t, "@(<|>)\nspeed: f32", {"private", "thread_local", "rodata", "export"}, {"test", "deprecated"})
	expect_at_top(t, "@(<|>)\nspeed := 1", {"thread_local"}, {"test"})
	expect_at_top(t, "@(<|>)\nEntity :: struct {}", {"private", "objc_class"}, {"test", "static"})
	expect_at_top(t, "@(<|>)\nLIMIT :: 3", {"private"}, {"test", "static", "link_name"})
	expect_at_top(t, "@(<|>)\nboth :: proc{stop}", {"private", "require_results"}, {"test", "link_name"})
	expect_at_top(t, "@(<|>)\nforeign lib {}", {"link_prefix", "default_calling_convention"}, {"test", "static"})
	expect_at_top(t, "@(<|>)\nforeign import lib \"system:c\"", {"extra_linker_flags", "require"}, {"test", "link_prefix"})
	expect_at_top(t, "@(<|>)", {"private", "test", "static", "objc_class"})
	expect_at_top(t, "@(pri<|>", {"private"}, {"test"})
	expect_inside(t, "@(<|>)\n\tcount := 1", {"static", "thread_local"}, {"private", "export"})
}

@(test)
attributes_are_offered_once :: proc(t: ^testing.T) {
	expect_at_top(t, "@(test, <|>)\nheal :: proc() {}", {"private"}, {"test"})
	expect_at_top(t, "@(private=\"file\", <|>)\nheal :: proc() {}", {"test"}, {"private"})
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
	expect_inside(t, "x: #<|>", {"soa", "simd", "type", "row_major"}, {"load", "partial"})
	expect_at_top(t, "Entity :: struct #<|> {}", {"packed", "raw_union", "align", "no_copy"}, {"no_nil", "load"})
	expect_at_top(t, "Entity :: struct #packed #<|> {}", {"align"}, {"packed", "load"})
	expect_at_top(t, "Entity :: struct #align(4) #<|> {}", {"packed"}, {"align"})
	expect_at_top(t, "Shape :: union #<|> {}", {"no_nil", "shared_nil", "align"}, {"packed"})
	expect_at_top(t, "heal :: #<|>", {"force_inline", "force_no_inline", "type", "load", "config"}, {"packed", "partial"})
	expect_at_top(t, "heal :: proc(#<|>", {"any_int", "no_alias", "by_ptr", "c_vararg"}, {"load", "packed"})
	expect_at_top(t, "heal :: proc(loc := #<|>)", {"caller_location", "caller_expression"}, {"any_int"})
	expect_at_top(t, "heal :: proc() -> (int, bool) #<|>", {"optional_ok", "optional_allocator_error", "no_bounds_check"}, {"packed", "load"})
	expect_at_top(t, "heal :: proc() -> int #<|> {}", {"no_bounds_check"}, {"load"})
	expect_at_top(t, "Entity :: struct {\n\t#<|>\n}", {"subtype"}, {"load"})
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
