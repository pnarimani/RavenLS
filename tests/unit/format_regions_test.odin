package unit_tests

import "../../src/format"
import "core:strings"
import "core:testing"

@(test)
formatting_leaves_regions_alone_that_turn_it_off :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-a  := 1
+a := 1
 // ravenls: format off
 identity := matrix[2, 2]int {
   1,0,
   0,1,
 } ;
 // ravenls: format on
-more  := 2
+more := 2
`)
}

@(test)
formatting_that_is_turned_off_stays_off_until_the_end :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-	a()  
+	a()
 	// ravenls: format off
 	b( 1 )  
 }


 c  := 1
`)
}

@(test)
code_moves_around_a_region_that_is_left_alone :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-  a( )
+	a()
   // ravenls: format off
   b( )
   // ravenls: format on
-  if c {
-    d( )
-  }
+	if c {
+		d()
+	}
 }
`)
}

@(test)
formatting_a_selection_changes_only_its_lines :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
 a( )
-b<sel|( )
-if c {
-d( )|>
-}
+	b()
+	if c {
+		d()
+}
 e( )
 }
`)
}

@(test)
formatting_a_selection_lines_up_with_the_code_around_it :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 Player :: struct {
 	name:      string,
-	<sel|health :   int,|>
+	health:    int,
 	position : [2]f32,
 	speed:     f32,
 }
`)
}

@(test)
formatting_a_selection_follows_the_indentation_of_the_file :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
     a()
-<sel|if b {
-c()
-}|>
+    if b {
+        c()
+    }
 }
`)
}

@(test)
formatting_keeps_broken_declarations_and_formats_the_others :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-a  := 1
+a := 1

 broken :: proc() {
   x := ( 1 + 
   y( )
 }

 also_broken :: proc( {
   z( )
 }

 whole :: proc() {
-  z( )
+	z()
 }
`)
}

@(test)
formatting_keeps_everything_after_a_brace_that_is_missing :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-a  := 1
+a := 1

 main :: proc() {
   if b {
     c( )
 }
`)
}

@(test)
formatting_keeps_a_string_that_never_ends :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

name  := "never
`)
}

@(test)
formatting_repairs_indentation_that_only_the_parser_dislikes :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() -> int {
 	x := half(4)
-	 return x;
- }
+	return x
+}
`)
}

@(test)
formatting_leaves_a_list_that_misses_its_operator :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 half_typed :: proc() {
   player ,enemy
   hit( )
 }

 whole :: proc() {
-  hit( )
+	hit()
 }
`)
}

@(test)
no_comma_is_added_to_a_line_that_is_left_alone :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

x := []int{
	1,
	// ravenls: format off
	2
	// ravenls: format on
}
`)
}

@(test)
a_selection_far_below_the_start_of_its_procedure_is_formatted_in_full :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	above := strings.concatenate({"package game\n\nmain :: proc() {\n", strings.repeat("\ta()\n", 80)})
	code := strings.concatenate({above, "\tif ready\n\t{\n\t\ta();\n\t}\n}\n"})
	formatted := format.apply(code, format.edits_in(code, {len(above), len(code)}))
	testing.expect_value(t, formatted, strings.concatenate({above, "\tif ready {\n\t\ta()\n\t}\n}\n"}))
}
