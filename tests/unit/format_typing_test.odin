package unit_tests

import "../../src/format"
import "core:strings"
import "core:testing"

@(test)
a_new_line_is_indented_and_the_last_one_formatted :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "\n", `
 package game

 main :: proc() {
 a  :=  1
-	if a==1 {
-<|>
+	if a == 1 {
+		
 	}
 b  :=  2
 }
`)
}

@(test)
a_line_that_was_split_is_formatted_on_both_sides :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "\n", `
 package game

 main :: proc() {
-	a(1 );
-<|>b( 2 )
+	a(1);
+	b(2)
 }
`)
}

@(test)
a_new_line_removes_the_indentation_of_a_blank_one :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "\n", `
 package game

 main :: proc() {
 	a()
-	
+
 	<|>
 	b()
 }
`)
}

@(test)
a_new_line_in_a_switch_goes_under_its_case :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "\n", `
 package game

 main :: proc() {
 	switch kind {
 	case .Stone:
-	<|>
+		
 	}
 }
`)
}

@(test)
a_new_line_in_unfinished_code_is_indented :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "\n", `
 package game

 main :: proc() {
-<|>
+	
`)
}

@(test)
a_closing_brace_formats_its_block :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "}", `
 package game

 main :: proc() {
 a( )
-	if b==1  {
-	c( )
-		}<|>
+	if b == 1 {
+		c()
+	}
 d( )
 }
`)
}

@(test)
a_semicolon_formats_its_line_and_stays :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, ";", `
 package game

 main :: proc() {
 a( )
-	b( 1,2 ) ;<|>
+	b(1, 2);
 c( )
 }
`)
}

@(test)
typing_in_text_and_comments_formats_nothing :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "}", `
 package game

 main :: proc() {
 	a( "}<|>" )
 }
`)
	expect_formatting_after_typing(t, "}", `
 package game

 // {  }<|>
 a  := 1
`)
	expect_formatting_after_typing(t, "\n", "\n package game\n \n a := `one  \n   <|>\n two`\n")
}

@(test)
typing_at_the_end_of_a_file_adds_no_line_break :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	brace := "package game\n\nf :: proc() {\n\ta := 1\n  }"
	testing.expect_value(t, format.apply(brace, format.edits_after_typing(brace, '}', len(brace))), "package game\n\nf :: proc() {\n\ta := 1\n}")
	semicolon := "package game\n\nx  := 1;"
	testing.expect_value(t, format.apply(semicolon, format.edits_after_typing(semicolon, ';', len(semicolon))), "package game\n\nx := 1;")
}

@(test)
formatting_an_empty_last_line_adds_no_line_break :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nA :: 1\n"
	testing.expect_value(t, format.apply(code, format.edits_in(code, {len(code), len(code)})), code)
	unfinished := "package game\n\nA :: 1\n  "
	testing.expect_value(t, format.apply(unfinished, format.edits_in(unfinished, {len(unfinished), len(unfinished)})), "package game\n\nA :: 1\n")
}

@(test)
closing_words_are_placed_while_the_block_around_them_is_open :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {before, after: string, typed: byte} {
		{"if a {\n\t\tb()\n\t\t}", "if a {\n\t\tb()\n\t}", '}'},
		{"x()\n\t\t{\n\t\tb()\n\t}", "x()\n\t{\n\t\tb()\n\t}", '}'},
		{"switch a {\n\t\tcase:\n", "switch a {\n\tcase:\n\t\t", '\n'},
		{"if a {\n\t\tb()\n\t\t} else {\n", "if a {\n\t\tb()\n\t} else {\n\t\t", '\n'},
		{"switch a {\n\tcase 1:\n\t\tb()\n\t\tcase 2:\n", "switch a {\n\tcase 1:\n\t\tb()\n\tcase 2:\n\t\t", '\n'},
	}
	for c in cases {
		code := strings.concatenate({"package a\n\nf :: proc() {\n\t", c.before})
		expected := strings.concatenate({"package a\n\nf :: proc() {\n\t", c.after})
		formatted := format.apply(code, format.edits_after_typing(code, c.typed, len(code)))
		testing.expectf(t, formatted == expected, "%q became %q", code, formatted)
	}
}

@(test)
a_file_typed_without_an_indenting_editor_ends_up_formatted :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	finished := "package a\n\nf :: proc(a: int) -> int {\n\tif a > 1 {\n\t\tfoo(a)\n\t} else {\n\t\tbar()\n\t}\n\tswitch a {\n\tcase 1:\n\t\tx()\n\tcase:\n\t\ty()\n\t}\n\twhen ODIN_DEBUG {\n\t\tfoo(Point{\n\t\t\tx = 1,\n\t\t})\n\t}\n\treturn a\n}\n"
	code := ""
	for line, number in strings.split_lines(finished) {
		if number > 0 {
			code = strings.concatenate({code, "\n"})
			code = format.apply(code, format.edits_after_typing(code, '\n', len(code)))
		}
		words := strings.trim_left(line, "\t")
		for i in 0 ..< len(words) {
			code = strings.concatenate({code, words[i:i + 1]})
			if words[i] == '}' || words[i] == ';' {
				code = format.apply(code, format.edits_after_typing(code, words[i], len(code)))
			}
		}
	}
	testing.expect_value(t, code, finished)
}

@(test)
a_line_break_behind_a_character_that_is_not_a_blank_keeps_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package a\n\nf :: proc() {\n\t\u00a0\n"
	formatted := format.apply(code, format.edits_after_typing(code, '\n', len(code)))
	testing.expectf(t, strings.contains(formatted, "\u00a0"), "%q", formatted)
}

@(test)
a_semicolon_that_ends_a_comment_changes_nothing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nf :: proc() {\n\tx  :=  1 // one;"
	testing.expect_value(t, format.apply(code, format.edits_after_typing(code, ';', len(code))), code)
}

@(test)
typing_in_a_group_keeps_the_column_of_the_lines_above :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nA       :: 1\nLONGEST :: 2\n\n// more of them\n\n// and another\n\nB       :: 3;"
	testing.expect_value(t, format.apply(code, format.edits_after_typing(code, ';', len(code))), code)
}

@(test)
a_line_break_behind_a_backslash_keeps_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for code in ([]string{
		"package a\n\nf :: proc(a, b: int) -> int {\n\tx := a \\\n\t\n}\n",
		"package a\n\nf :: proc(a, b: bool) {\n\tif a \\\n\t\n}\n",
		"package a\n\nf :: proc(a, b: int) -> int {\n\tif a > b {\n\t\treturn a \\\n\t\t\n\t}\n\treturn b\n}\n",
	}) {
		offset := strings.index(code, "\\\n") + 2
		formatted := format.apply(code, format.edits_after_typing(code, '\n', offset))
		testing.expectf(t, strings.contains(formatted, " \\\n"), "%q", formatted)
	}
}

@(test)
formatting_a_selection_that_ends_behind_a_backslash_keeps_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for code in ([]string{
		"package a\n\nf :: proc(a, b: int) -> bool {\n\treturn (\n\t\ta == 1 &&\n\t\tb == 1 \\\n\t)\n}\n",
		"package a\n\nf :: proc(a, b: int) -> int {\n\tx := a \\\n\t\t+ b\n\treturn x\n}\n",
		"package a\n\ng :: proc(a: int) {}\n\nf :: proc() {\n\tg \\\n\t(1)\n}\n",
	}) {
		backslash := strings.index_byte(code, '\\')
		selection := format.Range{strings.last_index_byte(code[:backslash], '\n') + 1, backslash - 1}
		formatted := format.apply(code, format.edits_in(code, selection))
		testing.expectf(t, strings.contains(formatted, " \\\n"), "%q", formatted)
	}
}

@(test)
padding_typed_ahead_stays_while_the_block_is_typed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for code in ([]string{
		"package game\n\nPlayer :: struct {\n\tname:   string,\n\t\n}\n",
		"package game\n\nKind :: enum {\n\tFirst    = 1,\n\t\n}\n",
		"package game\n\nWIDTH    :: 640\n",
		"package game\n\nPlayer :: struct {\n\tid: int,    // unique\n\t\n",
	}) {
		offset := strings.last_index_byte(code, '\n') + 1
		if blank := strings.index(code, "\t\n"); blank >= 0 {
			offset = blank + 1
		}
		testing.expect_value(t, format.apply(code, format.edits_after_typing(code, '\n', offset)), code)
	}
}

@(test)
a_new_line_above_more_fields_removes_stray_blanks :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "\n", `
 package game

 Player :: struct {
-	name:   string,
-<|>
+	name: string,
+	
 	id: int,
 }
`)
}
