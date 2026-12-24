package unit_tests

import "../testkit"
import "core:strings"
import "core:testing"

INVERT :: "Invert if"
SWAP :: "Invert if and swap the branches"
INVERT_WHEN :: "Invert when"

@(private = "file")
INVERSION_HEADER :: `package game

Point :: struct { x, y: int }
Kind :: enum { A, B }
Kinds :: bit_set[Kind]

run :: proc(a, b: int, x, y: f32, s, t: Kinds, e: Kind, flag, other, third: bool, m: Maybe(bool), p: Point, u: any) -> bool {
`

@(test)
invert_if_turns_a_wrapping_check_into_an_early_return :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 greet :: proc(player: ^Player) {
-	i<|>f player != nil {
-		wave(player)
-	}
+	if player == nil {
+		return
+	}
+	wave(player)
 }
`)
}

@(test)
invert_if_in_a_loop_continues_instead_of_returning :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 heal_all :: proc(players: []Player) {
 	for &player in players {
-		i<|>f player.health > 0 {
-			player.health += 1
-		}
+		if player.health <= 0 {
+			continue
+		}
+		player.health += 1
 	}
 }
=== player.odin
 package game

 Player :: struct { health: int }
`)
}

@(test)
invert_if_turns_an_early_return_back_into_a_wrapping_check :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 greet :: proc(player: ^Player) {
-	i<|>f player == nil {
-		return
-	}
-	wave(player)
+	if player != nil {
+		wave(player)
+	}
 }
`)
}

@(test)
invert_if_turns_an_early_continue_back_into_a_wrapping_check :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 heal_all :: proc(players: []int) {
 	outer: for health in players {
-		i<|>f health <= 0 {
-			continue outer
-		}
-		revive(health)
-		log(health)
+		if health > 0 {
+			revive(health)
+			log(health)
+		}
 	}
 }
`)
}

@(test)
invert_if_swaps_the_branches :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 greet :: proc(ready: bool) {
-	i<|>f ready {
+	if !ready {
+		wait()
+	} else {
 		start()
-	} else {
-		wait()
 	}
 	finish()
 }
`)
}

@(test)
invert_if_only_swaps_when_code_after_it_would_be_skipped :: proc(t: ^testing.T) {
	code := `
package game

greet :: proc(ready: bool) {
	i<|>f ready {
		start()
	}
	finish()
}
`
	expect_no_code_action(t, SWAP, code)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 greet :: proc(ready: bool) {
-	i<|>f ready {
+	if !ready {
+	} else {
 		start()
 	}
 	finish()
 }
`)
}

@(test)
invert_if_without_else_after_swapping_restores_the_text :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 greet :: proc(ready: bool) {
-	i<|>f !ready {
-	} else {
+	if ready {
 		start()
 	}
 	finish()
 }
`)
}

@(test)
invert_if_offers_to_swap_instead_of_leaving_early :: proc(t: ^testing.T) {
	expect_refactoring(t, title = SWAP, diff = `
 package game

 greet :: proc(ready: bool) {
-	i<|>f ready {
+	if !ready {
+	} else {
 		start()
 	}
 }
`)
}

@(test)
invert_if_keeps_a_last_return_of_a_value :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool) -> int {
 	total := 0
-	i<|>f ready {
-		total += 1
-	}
+	if !ready {
+		return total
+	}
+	total += 1
 	return total
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool) -> int {
 	total := 0
-	i<|>f !ready {
-		return total
-	}
-	total += 1
+	if ready {
+		total += 1
+	}
 	return total
 }
`)
}

@(test)
invert_if_moves_the_rest_of_a_procedure_with_results_into_the_check :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 parse :: proc(text: string) -> (value: int, ok: bool) {
-	i<|>f text == "" {
-		return 0, false
-	}
-	value = len(text)
-	return value, true
+	if text != "" {
+		value = len(text)
+		return value, true
+	}
+	return 0, false
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 parse :: proc(text: string) -> (value: int, ok: bool) {
-	i<|>f text != "" {
-		value = len(text)
-		return value, true
-	}
-	return 0, false
+	if text == "" {
+		return 0, false
+	}
+	value = len(text)
+	return value, true
 }
`)
}

@(test)
invert_if_leaves_a_loop_through_a_switch_with_continue :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(events: []int) {
 	for event in events {
 		switch event {
 		case 1:
-			i<|>f event > 0 {
-				handle(event)
-				break
-			}
+			if event <= 0 {
+				continue
+			}
+			handle(event)
+			break
 		}
 	}
 }
`)
}

@(test)
invert_if_in_a_case_that_is_not_the_end_of_the_loop_only_swaps :: proc(t: ^testing.T) {
	expect_no_code_action(t, SWAP, `
package game

run :: proc(events: []int) {
	for event in events {
		switch event {
		case 1:
			i<|>f event > 0 {
				handle(event)
			}
		}
		log(event)
	}
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(ready: bool) {
	{
		i<|>f ready {
			handle()
		}
	}
	log()
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(ready: bool) {
	defer i<|>f ready {
		handle()
	}
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(ready: bool) {
	#unroll for i in 0..<3 {
		i<|>f ready {
			handle(i)
		}
	}
}
`)
}

@(test)
invert_if_finds_the_end_through_blocks_and_checks :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(ready, loud: bool) {
 	when ODIN_DEBUG {
 		{
 			if loud {
-				i<|>f ready {
-					shout()
-				}
+				if !ready {
+					return
+				}
+				shout()
 			}
 		}
 	}
 }
`)
}

@(test)
invert_if_that_is_an_else_if_gets_a_block :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a, b: bool) {
 	if a {
 		first()
-	} else i<|>f b {
-		second()
+	} else {
+		if !b {
+			return
+		}
+		second()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a, b: bool) {
 	if a {
 		first()
-	} else {
-		i<|>f !b {
-			return
-		}
-		second()
+	} else if b {
+		second()
 	}
 }
`)
}

@(test)
invert_if_keeps_the_meaning_of_an_else_if_chain :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a, b: bool) {
-	i<|>f a {
-		first()
-	} else if b {
-		second()
-	} else {
-		third()
+	if !a {
+		if b {
+			second()
+		} else {
+			third()
+		}
+	} else {
+		first()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a, b: bool) {
-	i<|>f !a {
-		if b {
-			second()
-		} else {
-			third()
-		}
-	} else {
-		first()
+	if a {
+		first()
+	} else if b {
+		second()
+	} else {
+		third()
 	}
 }
`)
}

@(test)
invert_if_swaps_bodies_written_with_do :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
-	i<|>f a do first()
-	else do second()
+	if !a do second()
+	else do first()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
-	i<|>f a do first()
+	if !a do return
+	first()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
-	i<|>f !a do return
-	first()
+	if a do first()
 }
`)
}

@(test)
invert_if_keeps_one_line_checks_on_one_line :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
-	i<|>f a { first() }
+	if !a { return }
+	first()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
-	i<|>f !a { return }
-	first()
+	if a { first() }
 }
`)
}

@(test)
invert_if_moves_comments_and_blank_lines_with_their_code :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
 	// about the check
-	i<|>f a { // only when a
-		// first
-		first() // trailing
-
-		/* second */
-		second()
-	} // end
+	if !a { // only when a
+		return
+	} // end
+	// first
+	first() // trailing
+
+	/* second */
+	second()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
 	// about the check
-	i<|>f !a { // only when a
-		return
-	} // end
-	// first
-	first() // trailing
-
-	/* second */
-	second()
+	if a { // only when a
+		// first
+		first() // trailing
+
+		/* second */
+		second()
+	} // end
 }
`)
}

@(test)
invert_if_keeps_a_comment_of_the_early_return :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a: bool) {
-	i<|>f !a {
-		// nothing to do
-		return // really
-	}
-	first()
+	// nothing to do
+	// really
+	if a {
+		first()
+	}
 }
`)
}

@(test)
invert_if_indents_with_spaces_and_leaves_raw_strings_alone :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = "\n package game\n\n run :: proc(a: bool) {\n-  i<|>f a {\n-    print(`one\n-     two\n- `)\n-  }\n+  if !a {\n+    return\n+  }\n+  print(`one\n+     two\n+ `)\n }\n")
}

@(test)
invert_if_keeps_crlf_line_ends :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = "\n package game\r\n \r\n run :: proc(a: bool) {\r\n-\ti<|>f a {\r\n-\t\tfirst()\r\n-\t}\r\n+\tif !a {\r\n+\t\treturn\r\n+\t}\r\n+\tfirst()\r\n }\r\n")
	expect_refactoring(t, title = INVERT, diff = "\n package game\r\n \r\n run :: proc(a: bool) {\r\n-\ti<|>f !a {\r\n-\t\treturn\r\n-\t}\r\n-\tfirst()\r\n+\tif a {\r\n+\t\tfirst()\r\n+\t}\r\n }\r\n")
}

@(test)
invert_if_negates_like_a_person :: proc(t: ^testing.T) {
	conditions := [][2]string {
		{"a == b", "a != b"},
		{"a != b", "a == b"},
		{"a < b", "a >= b"},
		{"a <= b", "a > b"},
		{"a > b", "a <= b"},
		{"a >= b", "a < b"},
		{"x < y", "!(x < y)"},
		{"x >= 1", "!(x >= 1)"},
		{"1.5 > a", "!(1.5 > a)"},
		{"unknown < 1", "!(unknown < 1)"},
		{"s < t", "!(s < t)"},
		{"s <= {.A}", "!(s <= {.A})"},
		{"e < .B", "e >= .B"},
		{"!flag", "flag"},
		{"flag", "!flag"},
		{"!(a == b)", "a == b"},
		{"!(flag && other)", "flag && other"},
		{"true", "false"},
		{".A in s", ".A not_in s"},
		{".A not_in s", ".A in s"},
		{"flag && other", "!flag || !other"},
		{"flag || other", "!flag && !other"},
		{"!flag || !other", "flag && other"},
		{"a == b && x < y && flag", "a != b || !(x < y) || !flag"},
		{"flag || other && third", "!flag && (!other || !third)"},
		{"flag || (other && third)", "!flag && (!other || !third)"},
		{"(flag || other) && third", "(!flag && !other) || !third"},
		{"(a == b) && flag", "(a != b) || !flag"},
		{"m or_else false", "!(m or_else false)"},
		{"flag if other else third", "!(flag if other else third)"},
		{"check() or_return", "!(check() or_return)"},
		{"(Point{} == p)", "(Point{} != p)"},
		{"p == (Point{})", "p != (Point{})"},
		{"flag &&\n\t\tother", "!flag ||\n\t\t!other"},
		{"u.(bool)", "!u.(bool)"},
		{"cast(bool)a", "!cast(bool)a"},
	}
	for condition in conditions {
		before := strings.concatenate({INVERSION_HEADER, "\ti<|>f ", condition[0], " {\n\t\tfirst()\n\t}\n\treturn true\n}\n"}, context.temp_allocator)
		expected := strings.concatenate({INVERSION_HEADER, "\tif ", condition[1], " {\n\t\treturn true\n\t}\n\tfirst()\n\treturn true\n}\n"}, context.temp_allocator)
		actual := testkit.code_after_refactoring(t, INVERT, before)
		testing.expectf(t, actual == expected, "%q should become %q:\n%s", condition[0], condition[1], actual)
	}
}
