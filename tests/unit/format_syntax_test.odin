package unit_tests

import "../../src/format"
import "core:testing"

@(test)
formatting_keeps_text_and_comments_as_they_are :: proc(t: ^testing.T) {
	expect_formatting(t, "\n package game\n \n-help  := `usage:\n+help := `usage:\n   -v  verbose  \n \tdone`\n \n /* outer  \n   /* inner */\n     still outer */\n-main :: proc( ) {\n-  /* a  b */ run( )   // c  d\n+main :: proc() {\n+\t/* a  b */ run()   // c  d\n }\n")
}

@(test)
formatting_keeps_the_lines_that_decide_a_statement :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

main :: proc() {
	x := a +
		b
	y := a
	-b
	for x > 0 do x -= 1
	z := a if ready else b
	defer {
		stop()
	}
	loop: for {
		break loop
	}
	Handler :: proc()

	{
		run()
	}
	switch v in value {
	case int, f32:
	case:
	}
}
`)
}

@(test)
formatting_knows_directives_attributes_and_tags :: proc(t: ^testing.T) {
	expect_formatting(t, `
 #+build darwin,   linux
 #+private file
 package game

-@( private="file",require )
+@(private="file", require)
 @(link_name="run")
-run :: proc "c" ( x: i32 )->i32 #no_bounds_check {
-	#assert( size_of(int)==8 )
-	#partial switch  x { case 1: }
-	return #force_inline helper( x ) or_else #panic( "no" )
+run :: proc "c" (x: i32) -> i32 #no_bounds_check {
+	#assert(size_of(int) == 8)
+	#partial switch x { case 1: }
+	return #force_inline helper(x) or_else #panic("no")
 }

 Data :: struct #packed {
-	name:string "json:\"a  b\"",
+	name: string "json:\"a  b\"",
 }
`)
}

@(test)
formatting_knows_foreign_blocks_and_when :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 when ODIN_OS == .Darwin {
-foreign import lib "system:c"
+	foreign import lib "system:c"
 } else when ODIN_OS == .Windows {
-foreign import lib {
-"system:a.lib",
-"system:b.lib",
-}
+	foreign import lib {
+		"system:a.lib",
+		"system:b.lib",
+	}
 }

 @(default_calling_convention="c")
-foreign lib{
-  puts :: proc( text: cstring )->i32---
+foreign lib {
+	puts :: proc(text: cstring) -> i32 ---
 }
`)
}

@(test)
formatting_keeps_the_inside_of_assembly :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 divide :: asm(low, high, v: u64) -> (q, r: u64) [
 	low -> q = %rax,
 	high -> r = %rdx,
 ] {
-  div   v
+	div   v
 }

-run :: proc() {}  
+run :: proc() {}
`)
}

@(test)
formatting_keeps_a_byte_order_mark :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "\ufeffpackage game\n\nx  := 1\n"
	testing.expect_value(t, format.apply(code, format.edits_of(code)), "\ufeffpackage game\n\nx := 1\n")
	below_blank_lines := "\ufeff\n  /*\n  notes\n  */\npackage game\n"
	testing.expect_value(t, format.apply(below_blank_lines, format.edits_of(below_blank_lines)), "\ufeff/*\n  notes\n  */\npackage game\n")
}
