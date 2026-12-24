package unit_tests

import "../../src/format"
import "core:testing"

@(private = "file")
expect_same_meaning :: proc(t: ^testing.T, before, after: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	testing.expectf(t, format.means_the_same(before, after), "this should be allowed:\n%s\n--- to\n%s", before, after, loc = loc)
}

@(private = "file")
expect_different_meaning :: proc(t: ^testing.T, before, after: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	testing.expectf(t, !format.means_the_same(before, after), "this must be refused:\n%s\n--- to\n%s", before, after, loc = loc)
}

@(test)
the_safety_check_allows_other_spaces_and_blank_lines :: proc(t: ^testing.T) {
	expect_same_meaning(t, `
package game
main :: proc() {x:=1

	y := 2 // two
}
`, `
package game


main :: proc() { x := 1

y  := 2     // two
}
`)
}

@(test)
the_safety_check_refuses_lost_and_changed_tokens :: proc(t: ^testing.T) {
	expect_different_meaning(t, "package game\nx := 1\n", "package game\nx := 2\n")
	expect_different_meaning(t, "package game\nx := 1\ny := 2\n", "package game\nx := 1\n")
	expect_different_meaning(t, "package game\nx := - -1\n", "package game\nx := --1\n")
	expect_different_meaning(t, "package game\nx := `a\n\tb`\n", "package game\nx := `a\n b`\n")
}

@(test)
the_safety_check_refuses_lost_and_changed_comments :: proc(t: ^testing.T) {
	expect_different_meaning(t, "package game\n// one\nx := 1\n", "package game\nx := 1\n")
	expect_different_meaning(t, "package game\n/* a /* b */\n c */\nx := 1\n", "package game\n/* a /* b */\n  c */\nx := 1\n")
	expect_different_meaning(t, "package game\nx := 1 // one\ny := 2\n", "package game\n// one\nx := 1\ny := 2\n")
}

@(test)
the_safety_check_refuses_joined_statements :: proc(t: ^testing.T) {
	expect_different_meaning(t, "package game\nmain :: proc() {\n\ta()\n\tb()\n}\n", "package game\nmain :: proc() {\n\ta() b()\n}\n")
	expect_different_meaning(t, "package game\nmain :: proc() {\n\treturn\n\tb()\n}\n", "package game\nmain :: proc() {\n\treturn b()\n}\n")
}

@(test)
the_safety_check_refuses_a_block_that_becomes_a_body :: proc(t: ^testing.T) {
	expect_different_meaning(
		t,
		"package game\nmain :: proc() {\n\tHandler :: proc()\n\n\t{ stop() }\n}\n",
		"package game\nmain :: proc() {\n\tHandler :: proc()\n\t{ stop() }\n}\n",
	)
	expect_different_meaning(
		t,
		"package game\nmain :: proc() {\n\tHandler :: proc();\n\t{}\n}\n",
		"package game\nmain :: proc() {\n\tHandler :: proc()\n\t{}\n}\n",
	)
}

@(test)
the_safety_check_allows_optional_semicolons_commas_and_attached_braces :: proc(t: ^testing.T) {
	expect_same_meaning(
		t,
		"package game\nmain :: proc()\n{\n\ta(1,\n\t\t2);\n\tif b { c(); }\n\telse { d() }\n}\n",
		"package game\nmain :: proc() {\n\ta(\n\t\t1,\n\t\t2,\n\t)\n\tif b { c() } else { d() }\n}\n",
	)
}

@(test)
the_safety_check_refuses_code_that_stops_parsing :: proc(t: ^testing.T) {
	expect_different_meaning(t, "package game\nx := (1 +\n\t2)\n", "package game\nx := (\n\t1 +\n\t2,\n)\n")
	expect_different_meaning(t, "package game\nmain :: proc() {\n\tfor ;; {}\n}\n", "package game\nmain :: proc() {\n\tfor ; {}\n}\n")
}

@(test)
unsafe_edits_are_dropped_as_a_whole :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nx  := 1\ny  := 2\n"
	good := format.Edit{15, 16, ""}
	bad := format.Edit{24, 25, "3"}
	kept, is_kept := format.keep_if_safe(code, {good})
	testing.expect(t, is_kept && len(kept) == 1)
	dropped, is_dropped_kept := format.keep_if_safe(code, {good, bad})
	testing.expect(t, !is_dropped_kept && len(dropped) == 0)
}

@(test)
the_safety_check_finds_a_change_between_unchanged_declarations :: proc(t: ^testing.T) {
	expect_different_meaning(
		t,
		"package game\na :: proc() {\n\tx();\n}\nb :: proc() {\n\ty := [1]Handler{proc()\n\t\t{}}\n\tfor ;; {}\n}\nc :: 1\n",
		"package game\na :: proc() {\n\tx()\n}\nb :: proc() {\n\ty := [1]Handler{proc()\n\t\t{}}\n\tfor ; {}\n}\nc :: 1\n",
	)
	expect_same_meaning(t, "package game\na :: proc() {\n\tx();\n}\n\nc :: 1\n", "package game\na :: proc() {\n\tx()\n}\nc :: 1\n")
}

@(test)
the_safety_check_compares_changed_statements_inside_of_procedures :: proc(t: ^testing.T) {
	expect_same_meaning(
		t,
		"package game\n// runs\n@(private)\n@require\na :: #force_inline proc \"c\" (x: int = 1) -> int where true {\n\tb();\n\tfor i in 0..<3 {\n\t\tc();\n\t}\n\tif x { d() }\n\telse { e() }\n\treturn 1;\n}\n",
		"package game\n// runs\n@(private)\n@require\na :: #force_inline proc \"c\" (x: int = 1) -> int where true {\n\tb()\n\tfor i in 0..<3 {\n\t\tc()\n\t}\n\tif x { d() } else { e() }\n\treturn 1\n}\n",
	)
	expect_different_meaning(
		t,
		"package game\na :: proc() {\n\tb();\n\tfor ;; {\n\t}\n\tc()\n}\n",
		"package game\na :: proc() {\n\tb()\n\tfor ; {\n\t}\n\tc()\n}\n",
	)
	expect_different_meaning(
		t,
		"package game\na :: proc() {\n\tb();\n\tc = (1 +\n\t\t2)\n\td()\n}\n",
		"package game\na :: proc() {\n\tb()\n\tc = (1 +\n\t\t2,\n\t)\n\td()\n}\n",
	)
}

@(test)
the_safety_check_accepts_files_without_declarations :: proc(t: ^testing.T) {
	expect_same_meaning(t, "#+build linux\n/*\nAbout.\n*/\npackage game;\n", "#+build linux\n/*\nAbout.\n*/\npackage game\n")
	expect_same_meaning(t, "/*\nAbout.\n*/\n\n\npackage game", "/*\nAbout.\n*/\npackage game\n")
}

@(test)
an_attribute_on_its_own_line_leaves_the_file_formattable :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 @(private)
-f :: proc()
-{
-	a := 1;
+f :: proc() {
+	a := 1
 }

 @private
 // about g
-g :: proc()
-{
-	@(static)
-	count := 0;
+g :: proc() {
+	@(static)
+	count := 0
 	@(rodata)
-	table := [1]int{1};
+	table := [1]int{1}
 }
`)
}

@(test)
an_attribute_on_its_own_line_leaves_long_lines_breakable :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 @(private)
-spawn :: proc(name: string, health: int) {}
+spawn :: proc(
+	name: string,
+	health: int,
+) {}
=== odinls.json
 {"format": {"line_width": 30}}
`)
}
