package unit_tests

import "../../src/format"
import "core:strings"
import "core:testing"

@(test)
formatting_limits_blank_lines_and_removes_them_inside_of_braces :: proc(t: ^testing.T) {
	expect_formatting(t, `
-
 package game


-
-
 main :: proc() {
-
 	start()


 	stop()
-
 }
`)
}

@(test)
the_number_of_blank_lines_is_an_option :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

-
 main :: proc() {}
=== ravenls.json5
 {"format": {"max_blank_lines": 1}}
`)
}

@(test)
indentation_with_spaces_is_an_option :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
-	if ready &&
-	   alive {
-		start()
-	}
+  if ready &&
+     alive {
+    start()
+  }
 }
=== ravenls.json5
 {"format": {"indentation": "spaces", "tab_width": 2}}
`)
}

@(test)
indentation_with_spaces_settles_after_one_run :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
-	total := first +
-			bee("x",   1)
-	if ready {
-		if alive {
-			cow("y",   2)
-		}
-	}
+    total := first +
+            bee("x",   1)
+    if ready {
+        if alive {
+            cow("y",   2)
+        }
+    }
 }
=== ravenls.json5
 {"format": {"indentation": "spaces"}}
`)
}

@(test)
a_block_that_ends_outside_a_turned_off_region_settles_after_one_run :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nmain :: proc() {\n    a := 1\n// ravenls: format off\n    g :: proc() {\n        b :=  2\n// ravenls: format on\n    }\n}\n"
	once := format.apply(code, format.edits_of(code))
	testing.expect_value(t, once, "package game\n\nmain :: proc() {\n\ta := 1\n// ravenls: format off\n    g :: proc() {\n        b :=  2\n// ravenls: format on\n\t}\n}\n")
	testing.expect_value(t, format.apply(once, format.edits_of(once)), once)
}

@(test)
a_list_wrapped_on_a_hung_line_gets_spaces_past_the_hanging :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nmain :: proc() {\n\tif has(name) ||\n\t   has(label, \"a long enough text\", more) {\n\t}\n}\n"
	style := format.DEFAULT_STYLE
	style.line_width = 30
	style.indents_with_spaces = true
	once := format.apply(code, format.edits_of(code, style))
	testing.expect(t, !strings.contains(once, "\t"))
	testing.expect_value(t, format.apply(once, format.edits_of(once, style)), once)
}

@(test)
formatting_attaches_braces_to_their_statement :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-main :: proc()
-{
-	if ready
-	{
+main :: proc() {
+	if ready {
 		start()
-	}
-	else
-	{
+	} else {
 		stop()
 	}
 	{
 		wait()
 	}
 }
`)
}

@(test)
attached_braces_are_an_option :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
=== main.odin
package game

main :: proc()
{
	if ready {
		start()
	}
	else {
		stop()
	}
}
=== ravenls.json5
{"format": {"braces": "keep"}}
`)
}

@(test)
formatting_removes_unneeded_semicolons :: proc(t: ^testing.T) {
	expect_formatting(t, `
-package game;
+package game

-import "core:fmt";
+import "core:fmt"

 main :: proc() {
-	x := 1; // one
-	y := 22 ; // two
-	if x := 2; x > 1 { stop(); }
+	x := 1 // one
+	y := 22 // two
+	if x := 2; x > 1 { stop() }
 	a(); b()
 	for ;; {}
 	Handler :: proc();
 	{
 		run()
 	}
 }
`)
}

@(test)
removing_semicolons_is_an_option :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
=== main.odin
package game

score := 1;
=== ravenls.json5
{"format": {"semicolons": "keep"}}
`)
}

@(test)
formatting_adds_the_last_comma_of_a_list_with_its_own_lines :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 Kind :: enum {
 	Small,
-	Large // the last
+	Large, // the last
 }

 spawn :: proc(
 	kind: Kind,
-	count: int
+	count: int,
 ) {
 	place(
-		kind
+		kind,
 	)
 	total := (
 		count
 	)
 	place(kind,
 		count)
 }
`)
}

@(test)
adding_last_commas_is_an_option :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
=== main.odin
package game

Kind :: enum {
	Small,
	Large
}
=== ravenls.json5
{"format": {"trailing_commas": "keep"}}
`)
}

@(test)
formatting_leaves_braces_alone_that_have_a_reason_to_stand_apart :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

largest :: proc(a, b: $T) -> T
	where is_number(T)
{
	if      a > b { return a }
	else if a < b { return b }
	else          { return 0 }
}
`)
}

@(test)
aligning_every_group_is_an_option :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

-SMALL :: 1 // least
-MEDIUM :: 20 // most
+SMALL  :: 1  // least
+MEDIUM :: 20 // most

 LONGEST_NAME :: 3

 Player :: struct {
-	name: string,
+	name:           string,
 	// in points
-	kind: Kind,
+	kind:           Kind,
 	health, energy: int,
 }

 Kind :: enum {
-	Small = 1,
+	Small  = 1,
 	Medium = 2,
 }

 main :: proc() {
 	x := 1
 	longer := Player{
-		name = "a",
+		name   = "a",
 		energy = 2,
 	}
 }
=== ravenls.json5
 {"format": {"alignment": "always"}}
`)
}

@(test)
removing_alignment_is_an_option :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

-SMALL  :: 1  // least
+SMALL :: 1 // least
 MEDIUM :: 20 // most
=== ravenls.json5
 {"format": {"alignment": "never"}}
`)
}

@(test)
aligned_comments_follow_the_columns_before_them :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 Player :: struct {
-	a: int, // first
+	a:                      int, // first
 	position_x, position_y: int, // second
 }
=== ravenls.json5
 {"format": {"alignment": "always"}}
`)
}

@(test)
groups_that_lose_their_blank_line_are_aligned_at_once :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game
-
-A :: 1
-
-LONGER :: 2
+A      :: 1
+LONGER :: 2
=== ravenls.json5
 {"format": {"max_blank_lines": 0, "alignment": "always"}}
`)
}

@(test)
import_groups_that_lose_their_blank_line_are_sorted_at_once :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game
-
-import "core:os"
-
 import "core:fmt"
+import "core:os"
 @(require)
-
 import "core:strings"
=== ravenls.json5
 {"format": {"max_blank_lines": 0, "sort_imports": true}}
`)
}
