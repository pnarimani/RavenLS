package unit_tests

import "../../src/format"
import "core:strings"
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

@(test)
formatting_keeps_a_table_that_starts_with_padded_numbers :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

prices := [?]Price{
	.Stone = { 10,   7},
	.Wood  = { 12, 300},
}

Turn :: enum {
	Left  =  0,
	Right = -1,
}
`)
}

@(test)
formatting_finds_the_rest_of_a_column_a_few_lines_away :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

NAME      :: 1
a_very_long_name :: 2
another_long_name :: 3
OTHER     :: 4
`)
}

@(test)
formatting_keeps_right_aligned_rows_of_numbers :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

waves := [?]int{
	  0,  758, 1517,
	 71,  622, 1202,
	573, 1325,  829,
	 64,   38,    8,
}
`)
}

@(test)
formatting_aligns_the_same_way_after_moving_lines :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 KERNEL  :: 1
-	OS_TYPE :: 1
+OS_TYPE :: 1
`)
}

@(test)
formatting_keeps_columns_across_separate_lists :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

table := [Kind][]Entry{
	.Stone = {
		{.Stone, 1},      {weight = 3},
	},
	.Wood = {
		{.Wood, 22},      {weight = 1},
	},
}
`)
}

@(test)
formatting_gives_every_member_of_a_column_its_space :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-	check("three",  3, 1)
-	check("eleven",11, 2)
+	check("three",   3, 1)
+	check("eleven", 11, 2)
 }
`)
}

@(test)
formatting_leaves_a_group_alone_that_was_never_aligned :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

Player :: struct {
	name: string,
	health: int,
	experience: int,
	id: int,
}
`)
}

@(test)
formatting_keeps_numbers_aligned_in_code_indented_with_spaces :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 table := [?]int{
-      1,  20,
-    300,   4,
+	  1,  20,
+	300,   4,
 }
`)
}

@(test)
accidental_columns_settle_after_one_run :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nsend\t   :: proc(socket: int,  buf: []byte, to: int)\t   ->\t   (n: int, err: int)  {}\nstop  ::   proc(socket: int, manner: int) ->   (err: int) {}\nopen :: proc(family: int, protocol:\t   int) -> (socket:   int, err: int)\t   {}\n"
	once := format.apply(code, format.edits_of(code))
	testing.expect(t, once != code, "nothing was formatted")
	testing.expect_value(t, format.apply(once, format.edits_of(once)), once)
}

@(test)
a_column_never_pads_a_dense_operator :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package d\nS={{CMN,\t   {._REG,.W_EXTENDED,.NONE,.NONE,.NONE},   {.RN,.RM,.NONE,.NONE,.NONE},\t   E,  {sets_flags=true, }},\n{ .CMN,  {.XSP_REG,.X_EXTENDED,.NONE,.NONE,.NONE},   {.RN,.RM,.NONE,.NONE,.NONE},  0xAB20001F, 0xFFE0001F,   .BASE,  {sets_flags=true, is_64=true,  explicit_coun2}},\n{\t .CMN, {.WSP_REG,.IMM_12,.NONE,.NONE,.NONE},\t   {.RN,.IMM12,.NONE,.NONE,.NONE},  0x3100001F,  0xFF80001F,\t   .BASE,   {sets_flags=true, explicit_count=2}},\n{  .CMN, {.XSP_REG,.IMM_12,.NONE,.NONE,.NONE}, {.RN,.IMM12NONE,.NONE,.NONE},\txB100001F,   0xFF80001F,\t  .BASE,  {sets_flags=true,is_64=true,  explicit_coun2}}}"
	once := format.apply(code, format.edits_of(code))
	testing.expect(t, once != code, "nothing was formatted")
	testing.expect_value(t, format.apply(once, format.edits_of(once)), once)
	testing.expectf(t, !strings.contains(once, "  =") && !strings.contains(once, "\t="), "a dense operator was padded:\n%s", once)
}

@(test)
a_hung_line_is_noticed_once_formatting_moved_the_bracket_above_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "}\npush  ::\t proc(r:\t   ^Range, i:  u16) { if\t   }\nemit_range ::   proc(sb:   ){{}\n}ite_row\t   ::   proc(sb:   ^strings.Builder,\t   me\n                  enc:[4]lib.Operand_Encoding,opcode){(\"\")}"
	once := format.apply(code, format.edits_of(code))
	testing.expect(t, once != code, "nothing was formatted")
	testing.expect_value(t, format.apply(once, format.edits_of(once)), once)
}

@(test)
formatting_keeps_assignments_aligned_at_their_end :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

size_of_all :: proc() -> (size: int) {
	size  = 2
	size += size_of(Header)
	size <<= 1
	return
}

validate :: proc(size: int) {
	size := size
	size  = round_up(size)
}

open :: proc(w: ^Writer) {
	header    := header_of(w)
	w.out[0]  = header[0]
	w.out[1]  = header[1]
	w.out_len = 2
	w.digest  = 1
}
`)
}

@(test)
formatting_keeps_operands_aligned_on_the_right :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

encode :: proc(x: u32) -> [4]u8 {
	return {
		u8(x >> 24) & 0xff,
		u8(x >> 16) & 0xff,
		u8(x >>  8) & 0xff,
		u8(x >>  0) & 0xff,
	}
}

store :: proc(code: []u8, word: u16) {
	code[0] = u8(word >>  8)
	code[1] = u8(word >> 16)
}
`)
}

@(test)
formatting_keeps_blanks_behind_a_bracket_that_line_up_with_the_next_line :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
 	b := u8( v        & 31) << 3
 	g := u8((v >>  5) & 31) << 3
 	r := u8((v >> 10) & 31) << 3
 	case_of( 100,   7)
 	case_of( 32000, 3)
-	stray( 1)
+	stray(1)
 }
`)
}

@(test)
a_declaration_written_apart_aligns_the_same_once_it_is_joined :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 f :: proc() {
 	if low != high {
-	d:   =   high  - low
-	s  =   d / 2
-	h  *= 1.0 / 6.0
+		d := high - low
+		s  = d / 2
+		h *= 1.0 / 6.0
 	}
 }
`)
}

@(test)
nothing_lines_up_with_a_semicolon_that_goes_away :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package x\n\nf :: proc() {\n\ttest_thread(  )\n\ttest_sjlj()   ;\n}\n"
	formatted := format.apply(code, format.edits_of(code))
	testing.expect_value(t, formatted, "package x\n\nf :: proc() {\n\ttest_thread()\n\ttest_sjlj()\n}\n")
}

@(test)
conditions_padded_behind_their_keyword_stay_aligned :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

f :: proc(a, bb: int) {
	if  a == 1 do return
	if bb == 1 do return
}
`)
}

@(test)
padded_closing_braces_stay_aligned_across_other_lines :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

main :: proc() {
	a := {first, other }
	b := 1
	c := {x, 200       }
}
`)
}
