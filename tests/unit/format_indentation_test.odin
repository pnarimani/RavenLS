package unit_tests

import "core:testing"

@(test)
formatting_indents_the_contents_of_blocks_by_one_tab :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-if ready {
-  start()
-    }
+	if ready {
+		start()
+	}
 	for i in 0..<3 {
-	step(i)
-	} // done
-	  {
+		step(i)
+	} // done
+	{
 		stop()
 	}
-	}
+}
`)
}

@(test)
formatting_keeps_case_in_the_column_of_its_switch :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
 	switch state {
-		case .Ready:
-			start()
-			if fast {
-				run()
-			}
-		case:
-			stop()
+	case .Ready:
+		start()
+		if fast {
+			run()
+		}
+	case:
+		stop()
 	}
 	#partial switch value in shape {
 	case Circle, Square:
-	draw(value)
+		draw(value)
 	}
 }
`)
}

@(test)
formatting_indents_fields_arguments_and_values :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 Player :: struct {
-  health: int,
-		position: struct {
-	x, y: f32,
-	},
+	health: int,
+	position: struct {
+		x, y: f32,
+	},
 }

 Kind :: enum {
-Enemy,
+	Enemy,
 }

 speeds := [?]int{
-		1,
-		2,
+	1,
+	2,
 }

 spawn :: proc(
-		kind: Kind,
-		count: int,
-	) -> int {
+	kind: Kind,
+	count: int,
+) -> int {
 	return place(
-			kind,
-			{
-			x = 1,
-			},
-			)
+		kind,
+		{
+			x = 1,
+		},
+	)
 }
`)
}

@(test)
formatting_moves_continued_lines_with_their_statement :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-  if ready &&
-     alive {
-    start(1,
-          2)
-  }
+	if ready &&
+	   alive {
+		start(1,
+		      2)
+	}
 	total := first +
 		second +
 		third
 	apply(proc() {
-	x := 1
+		x := 1
 	}, total)
 }
`)
}

@(test)
formatting_moves_procedures_inside_of_hanging_arguments :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-		visit(tree,
-		      proc(node: Node) {
-		      	show(node)
-		      })
+	visit(tree,
+	      proc(node: Node) {
+	      	show(node)
+	      })
 }
`)
}

@(test)
formatting_keeps_where_clauses_and_else_with_their_owner :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 largest :: proc(a, b: $T) -> T
 	where is_number(T) {
-		if a > b {
-			return a
-		}
-			else {
-			return b
-		}
+	if a > b {
+		return a
+	} else {
+		return b
+	}
 }
`)
}

@(test)
formatting_indents_comments_like_the_code_they_belong_to :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-// starts here
+	// starts here
 	switch state {
-		// the usual case
-		case .Ready:
-			start()
-			// and on
-		case .Done:
-			// nothing
+	// the usual case
+	case .Ready:
+		start()
+		// and on
+	case .Done:
+		// nothing
 	}
-		/* first
-	second */
+	/* first
+	second */
 }
`)
}

@(test)
formatting_never_touches_the_inside_of_raw_strings :: proc(t: ^testing.T) {
	expect_formatting(t, "\n package game\n \n main :: proc() {\n-  text := `one\n+\ttext := `one\n   two\t\n    three`\n-  show(text)\n+\tshow(text)\n }\n")
}

@(test)
formatting_indents_conditional_and_foreign_declarations :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 when ODIN_OS == .Windows {
-foreign import kernel "system:Kernel32.lib"
+	foreign import kernel "system:Kernel32.lib"
 } else when ODIN_OS == .Linux {
-foreign import kernel {
-"system:c",
-}
+	foreign import kernel {
+		"system:c",
+	}
 }

 @(default_calling_convention = "c")
 foreign kernel {
-@(link_name = "wait")
-pause :: proc(time: int) ---
+	@(link_name = "wait")
+	pause :: proc(time: int) ---
 }
`)
}

@(test)
formatting_tells_a_set_in_a_switch_from_its_body :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

main :: proc() {
	switch flags & {.Fast, .Slow} {
	case {.Fast}:
		run()
	}
	for mode in ([]Mode{.Fast}) {
		run()
	}
}
`)
}

@(test)
formatting_ends_a_diverging_type_at_the_end_of_its_line :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 Exit :: #type proc() -> !

-  score := 1
+score := 1
 when FAST {
 	run :: proc() {}
 }
`)
}

@(test)
formatting_moves_lines_that_hang_under_an_argument :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-spawn :: proc (name:   string,
-               health: int) {
-	create( name,
-	        Player{health,
-	               1})
+spawn :: proc(name:   string,
+              health: int) {
+	create(name,
+	       Player{health,
+	              1})
 }
`)
}

@(test)
formatting_indents_lines_after_a_backslash :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-  total := first \
-    + second
+	total := first \
+		+ second
 }
`)
}

@(test)
closing_brackets_of_lists_that_start_beside_their_bracket_stay :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

main :: proc() {
	spawn(first,
		second,
		third,
	)
	x := []int{1, 2,
		3, 4,
	}
	w := Point{x = 1,
		y = 2,
	}
}

f :: proc(a: int,
	b: int,
) -> int {
	return 1
}

g :: proc(a: int,
          b: int,
) -> int {
	return 1
}
`)
}

@(test)
a_last_comma_that_is_added_leaves_its_closing_bracket :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
 	spawn(first,
 		second,
-		third
+		third,
 	)
 	x := []int{1, 2,
-		3, 4
+		3, 4,
 	}
 }
`)
}

@(test)
a_comment_over_several_lines_at_the_margin_stays_there :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 when ODIN_DEBUG {
 /*
 About the hook.
 */
-hook := 1
+	hook := 1
-  // one line
+	// one line
 }
`)
}
