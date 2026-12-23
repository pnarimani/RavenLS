package unit_tests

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
=== odinls.json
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
=== odinls.json
 {"format": {"indentation": "spaces", "tab_width": 2}}
`)
}
