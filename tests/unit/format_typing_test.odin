package unit_tests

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
