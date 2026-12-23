package unit_tests

import "core:testing"

@(test)
formatting_keeps_columns_that_line_up :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

Player :: struct {
	name:   string,
	health: int,    // in points
	speed:  f32,    // in meters
}

SMALL  :: 1
MEDIUM :: 20
LARGE  :: 300

main :: proc() {
	x      := 1
	longer := 2
	switch x {
	case 1:   run()
	case 100: stop()
	}
}
`)
}

@(test)
formatting_removes_spaces_that_line_up_with_nothing :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-score   := 1
+score := 1

 Player :: struct {
 	name: string,
-	health:     int,
+	health: int,
 	speed: f32,
 }
`)
}

@(test)
formatting_keeps_tables_with_numbers_on_the_right :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

prices := [?]Price{
	{  1,  -20, "stone"},
	{ 10, 3000, "wood"},
	{200,    4, "gold"},
}
`)
}

@(test)
formatting_moves_a_column_when_its_lines_change :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 Player :: struct {
-	name       :string,
-	health,mana:int,
+	name        : string,
+	health, mana: int,
 }

 main :: proc() {
-	x:=1       // first
-	other:=22  // second
+	x := 1       // first
+	other := 22  // second
 }
`)
}

@(test)
formatting_keeps_columns_across_nested_fields_and_comments :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

Player :: struct {
	name:     string,
	// where the player stands
	position: struct {
		x, y: f32,
	},

	size:     f32,
}
`)
}

@(test)
formatting_keeps_a_comment_under_the_comment_it_continues :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
 	x := 1 // first
 	       // still first
-	y:=2  // second
-	      // still second
+	y := 2  // second
+	        // still second
 }
`)
}

@(test)
formatting_measures_columns_in_characters :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

names := [?]Name{
	{"Zoë",   1},
	{"Peter", 2},
}
`)
}

@(test)
formatting_replaces_tabs_between_columns_by_spaces :: proc(t: ^testing.T) {
	expect_formatting(t, "\n package game\n \n-A\t\t:: 1\n-LONG\t:: 2\n+A       :: 1\n+LONG    :: 2\n")
}
