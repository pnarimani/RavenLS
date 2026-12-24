package unit_tests

import "../../src/arenas"
import "../../src/format"
import "../../src/syntax"
import "core:strings"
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

@(test)
a_comment_behind_a_file_tag_leaves_the_file_formattable :: proc(t: ^testing.T) {
	expect_formatting(t, `
 #+build darwin, linux // only unix
 package game

 main :: proc() {
-    x:=1;
+	x := 1
 }
`)
}

@(test)
semicolons_that_a_split_header_needs_stay :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
 	if err := foo();
 	   err != nil {
-		bar();
+		bar()
 	}
 	for i := 0;
 	    i < 3;
 	    i += 1 {
-		bar();
+		bar()
 	}
 	switch kind := kind_of();
 	kind {
 	}
-	for x in items do bar();
-	if ready do bar();
+	for x in items do bar()
+	if ready do bar()
 }

-g :: proc()
-{
-	a := 1;
+g :: proc() {
+	a := 1
 }
`)
}

@(test)
a_header_with_a_do_stays_on_its_line :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
 	for x in between(first, second) do handle(x)
 	if within(first, second) do handle(first)
-	handle(first, second, third, fourth, fifth)
+	handle(
+		first,
+		second,
+		third,
+		fourth,
+		fifth,
+	)
 }
=== odinls.json
 {"format": {"line_width": 30}}
`)
}

@(test)
only_the_declaration_that_is_refused_keeps_its_words :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
 	x: proc()
 	{
 		a();
 	}
-	y  :=  1;
+	y := 1;
 }

-g :: proc()
-{
-	a := 1;
+g :: proc() {
+	a := 1
 }
`)
}

@(test)
no_comma_is_added_behind_a_semicolon :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nmain :: proc() {\n\tspawn(first_argument, second_argument;;)\n}\n"
	style := format.DEFAULT_STYLE
	style.line_width = 30
	formatted := format.apply(code, format.edits_of(code, style))
	testing.expect(t, !strings.contains(formatted, ";;,"), formatted)
}

@(test)
a_change_next_to_code_that_the_parser_skips_is_refused :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "\nults)\nforei lib\\\n {\n}"
	formatted := format.apply(code, format.edits_in(code, {6, 10}))
	testing.expectf(t, strings.contains(formatted, "lib\\\n"), "%q", formatted)
}

@(test)
typing_keeps_a_blank_at_the_end_of_a_file_tag :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "#+private\n#+build darwin, netbsd, \n"
	testing.expect_value(t, format.apply(code, format.edits_after_typing(code, '\n', len(code) - 1)), code)
}

@(test)
a_comment_inside_an_attribute_leaves_the_file_formattable_beside_a_syntax_tree :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package x\n\n@ // one\n(default_calling_convention = \"c\")\nforeign lib {\n\tread :: proc(a:int) ---\n}\n\n@(private) /* two */\n// three\nf :: proc()\n{\n\ta := 1;\n}\n\n@ /* four */ private\ng :: proc()\n{\n}\n"
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	file := syntax.create(&pool, "x.odin", 0, code)
	defer syntax.release(file)
	formatted := format.apply(code, format.edits_of(code, known = {tree = syntax.tree(file)}))
	testing.expect_value(t, formatted, "package x\n\n@ // one\n\t(default_calling_convention = \"c\")\nforeign lib {\n\tread :: proc(a: int) ---\n}\n\n@(private) /* two */\n// three\nf :: proc() {\n\ta := 1\n}\n\n@ /* four */ private\ng :: proc() {\n}\n")
}

@(test)
the_checked_excerpt_keeps_the_indentation_of_its_first_line :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package x\n\nf :: proc() {\n\tfor {\n x = y\n\t\tg(z);\n\t}\n}\n/* open"
	formatted := format.apply(code, format.edits_of(code))
	testing.expect_value(t, formatted, "package x\n\nf :: proc() {\n\tfor {\n\t\tx = y\n\t\tg(z)\n\t}\n}\n/* open")
}
