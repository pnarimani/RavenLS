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

first :: proc() {}
check :: proc() -> bool { return true }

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
invert_if_offers_nothing_for_a_check_with_code_after_it :: proc(t: ^testing.T) {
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
	expect_no_code_action(t, INVERT, code)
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
invert_if_offers_nothing_but_leaving_early_without_an_else :: proc(t: ^testing.T) {
	expect_no_code_action(t, SWAP, `
package game

greet :: proc(ready: bool) {
	i<|>f ready {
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

@(test)
invert_if_swaps_the_branches_of_a_when_that_has_two :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT_WHEN, diff = `
 package game

 run :: proc() {
-	wh<|>en ODIN_DEBUG {
-		first()
-	} else {
-		second()
-	}
+	when !ODIN_DEBUG {
+		second()
+	} else {
+		first()
+	}
 }
`)
	expect_refactoring(t, title = INVERT_WHEN, diff = `
 package game

-wh<|>en ODIN_OS == .Windows {
-	SEPARATOR :: '\\'
-} else when ODIN_OS == .Linux {
-	SEPARATOR :: '/'
-}
+when ODIN_OS != .Windows {
+	when ODIN_OS == .Linux {
+		SEPARATOR :: '/'
+	}
+} else {
+	SEPARATOR :: '\\'
+}
`)
	for title in ([]string{INVERT, INVERT_WHEN}) {
		expect_no_code_action(t, title, `
package game

run :: proc() {
	wh<|>en ODIN_DEBUG {
		first()
	}
}
`)
	}
}

@(test)
invert_if_is_offered_on_the_keyword_and_the_condition_only :: proc(t: ^testing.T) {
	expect_no_code_action(t, INVERT, `
package game

run :: proc(ready: bool) {
	if ready {
		fi<|>rst()
	}
}
`)
	expect_no_code_action(t, INVERT, `
package game

run :: proc(ready: bool) {
	fi<|>rst()
	if ready {
		second()
	}
}
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(ready: bool) {
-	if rea<|>dy {
-		first()
-	}
+	if !ready {
+		return
+	}
+	first()
 }
`)
}

@(test)
invert_if_stays_away_from_code_it_cannot_read :: proc(t: ^testing.T) {
	expect_no_code_action(t, INVERT, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
		first(
	}
}
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(ready: bool) {
-	i<|>f ready {
-		first()
-	}
+	if !ready {
+		return
+	}
+	first()
 }

 broken :: proc() {
 	first(
 }
`)
}

@(test)
invert_if_refuses_what_an_early_exit_would_change :: proc(t: ^testing.T) {
	refusals := [][2]string {
		{"the 'if' has a label", "run :: proc(ready: bool) {\n\tcheck: i<|>f ready {\n\t\tfirst()\n\t}\n}\n"},
		{"directive", "run :: proc(ready: bool) {\n\t#no_bounds_check i<|>f ready {\n\t\tfirst()\n\t}\n}\n"},
		{"shares its line", "run :: proc(ready: bool) {\n\tfirst(); i<|>f ready {\n\t\tsecond()\n\t}\n}\n"},
		{"brace", "run :: proc(ready: bool) {\n\ti<|>f ready { first()\n\t\tsecond()\n\t}\n}\n"},
		{"'guard' runs more code", "unlock :: proc() {}\n@(deferred_none = unlock)\nguard :: proc() -> bool { return true }\nrun :: proc() {\n\ti<|>f guard() {\n\t\tfirst()\n\t}\n}\n"},
		{"'lock' runs more code", "unlock :: proc(n: int) {}\n@(deferred_in = unlock)\nlock_number :: proc(n: int) -> bool { return true }\nlock_text :: proc(s: string) -> bool { return true }\nlock :: proc{lock_number, lock_text}\nrun :: proc() {\n\ti<|>f lock(1) {\n\t\tfirst()\n\t}\n}\n"},
		{"'x' is already declared", "run :: proc(ready: bool) {\n\tx := 2\n\tuse(x)\n\ti<|>f ready {\n\t\tx := 1\n\t\tuse(x)\n\t}\n}\n"},
		{"'x' is already declared", "f :: proc() -> int { return 1 }\nrun :: proc() {\n\tx := 5\n\tuse(x)\n\ti<|>f x := f(); x > 0 {\n\t\tuse(x)\n\t}\n}\n"},
		{"'n' is already declared", "count :: proc(ready: bool) -> (n: int) {\n\ti<|>f ready {\n\t\tn := 1\n\t\tuse(n)\n\t}\n\treturn\n}\n"},
		{"constant 'K'", "K :: 1\nrun :: proc(ready: bool) {\n\tuse(K)\n\ti<|>f ready {\n\t\tK :: 2\n\t\tuse(K)\n\t}\n}\n"},
		{"'using'", "run :: proc(ready: bool, p: ^Point) {\n\ti<|>f ready {\n\t\tusing p\n\t\tx = 1\n\t}\n}\n"},
		{"'defer'", "count :: proc(ready: bool) -> int {\n\ttotal := 0\n\ti<|>f ready {\n\t\tdefer total = 5\n\t\ttotal = 1\n\t}\n\treturn total\n}\n"},
		{"'defer'", "unlock :: proc() {}\n@(deferred_none = unlock)\nguard :: proc() -> bool { return true }\ncount :: proc(ready: bool) -> int {\n\ttotal := 0\n\ti<|>f ready {\n\t\tguard()\n\t\ttotal = 1\n\t}\n\treturn total\n}\n"},
		{"uses 'x', which the 'if' declares", "count :: proc() -> int {\n\tx := 5\n\ti<|>f x := 1; x > 0 {\n\t\tuse(x)\n\t}\n\treturn x\n}\n"},
		{"another 'x'", "count :: proc(ready: bool) -> int {\n\ti<|>f ready {\n\t\tx := 1\n\t\tuse(x)\n\t}\n\treturn x\n}\nx := 3\n"},
		{"another 'x'", "f :: proc() -> int { return 1 }\nx := 3\nrun :: proc() {\n\ti<|>f x := f(); x > 0 {\n\t\treturn\n\t}\n\tuse(x)\n}\n"},
		{"the constant 'K'", "K :: 1\nrun :: proc(ready: bool) {\n\tuse(K)\n\ti<|>f ready {\n\t\treturn\n\t}\n\tK :: 2\n\tuse(K)\n}\n"},
	}
	for refusal in refusals {
		expect_refused_refactoring(t, INVERT, refusal[0], strings.concatenate({"package game\n\nPoint :: struct { x: int }\nfirst :: proc() {}\nsecond :: proc() {}\nuse :: proc(x: int) {}\n", refusal[1]}, context.temp_allocator))
	}
}

@(test)
invert_if_keeps_an_init_statement_in_reach :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 next :: proc() -> int { return 1 }

 run :: proc() {
-	i<|>f x := next(); x > 0 {
-		use(x)
-	}
+	x := next()
+	if x <= 0 {
+		return
+	}
+	use(x)
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 check :: proc() -> bool { return true }

 run :: proc() {
-	i<|>f ok := check(); !ok {
-		report()
-	}
+	if ok := check(); ok {
+		return
+	}
+	report()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 next :: proc() -> int { return 1 }

 run :: proc() {
-	i<|>f x := next(); x > 0 {
-		return
-	}
-	rest()
+	if x := next(); x <= 0 {
+		rest()
+	}
 }
`)
}

@(test)
invert_if_keeps_a_defer_that_runs_at_the_same_time :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(ready: bool) {
-	i<|>f ready {
-		defer done()
-		work()
-	}
+	if !ready {
+		return
+	}
+	defer done()
+	work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(ready: bool) {
-	i<|>f !ready {
-		return
-	}
-	defer done()
-	work()
+	if ready {
+		defer done()
+		work()
+	}
 }
`)
}

@(test)
invert_if_copies_a_plain_return_for_named_results :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool) -> (n: int) {
-	i<|>f ready {
-		n = 1
-	}
-	return
+	if !ready {
+		return
+	}
+	n = 1
+	return
 }
`)
}

@(test)
invert_if_leaves_a_case_by_reaching_its_end :: proc(t: ^testing.T) {
	expect_no_code_action(t, INVERT, `
package game

run :: proc(x: int, ready: bool) {
	switch x {
	case 1:
		i<|>f ready {
			return
		}
		work()
		fallthrough
	case:
	}
}
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(x: int, ready: bool) {
 	switch x {
 	case 1:
-		i<|>f ready {
-			break
+		if !ready {
+			work()
 		}
-		work()
 	}
 }
`)
}

@(test)
invert_if_drops_an_empty_body_when_it_swaps :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(ready: bool) {
-	i<|>f ready {} else { work() }
+	if !ready { work() }
 	work()
 }
`)
}

@(test)
invert_if_sees_the_names_a_when_shares_its_block_with :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INVERT, "'x' is already declared", `
package game

run :: proc(ready: bool) {
	x := 1
	use(x)
	when ODIN_DEBUG {
		i<|>f ready {
			x := 2
			use(x)
		}
	}
}
`)
}

@(test)
invert_if_does_not_move_a_context_past_a_returned_value :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INVERT, "'context'", `
package game

make_number :: proc() -> int { return context.user_index }
work :: proc() {}

count :: proc(ready: bool) -> int {
	i<|>f ready {
		context.user_index = 1
		work()
	}
	return make_number()
}
`)
}

@(test)
invert_if_keeps_a_directive_with_the_code_that_moves :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(ready: bool, x: int) {
-	i<|>f !ready {
-		return
-	}
-	#partial switch x {
-	case 1:
-	}
+	if ready {
+		#partial switch x {
+		case 1:
+		}
+	}
 }
`)
}

@(test)
invert_if_wraps_code_that_always_leaves :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(items: []int) {
 	outer: for item in items {
 		for {
-			i<|>f item < 0 {
-				break outer
-			}
-			use(item)
-			continue outer
+			if item >= 0 {
+				use(item)
+				continue outer
+			}
+			break outer
 		}
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool) -> int {
-	i<|>f !ready {
-		return 0
-	}
-	size := 1
-	return size
+	if ready {
+		size := 1
+		return size
+	}
+	return 0
 }

 size :: 3
`)
}

@(test)
invert_if_keeps_a_defer_after_the_check_from_reaching_its_return :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool, x: int) -> int {
 	total := 0
 	switch x {
 	case 1:
-		i<|>f ready {
-			return total
-		}
-		defer total = 5
-		work()
-		return total
+		if !ready {
+			defer total = 5
+			work()
+			return total
+		}
+		return total
 	}
 	return x
 }
`)
}

@(test)
invert_if_copies_and_tells_apart_bare_jumps :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 use :: proc(x: int) {}

 run :: proc(items: []int) {
 	for item in items {
-		i<|>f item > 0 {
-			use(item)
-		}
-		continue
+		if item <= 0 {
+			continue
+		}
+		use(item)
+		continue
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 use :: proc(x: int) {}

 run :: proc(items: []int) {
 	for item in items {
-		i<|>f item > 0 {
-			use(item)
-			continue
-		}
-		break
+		if item <= 0 {
+			break
+		}
+		use(item)
+		continue
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 use :: proc(x: int) {}

 run :: proc(items: []int) {
 	for item in items {
-		i<|>f item <= 0 {
-			break
-		}
-		use(item)
-		continue
+		if item > 0 {
+			use(item)
+			continue
+		}
+		break
 	}
 }
`)
}

@(test)
invert_if_looks_for_deferred_calls_inside_a_when_without_else :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool) -> int {
 	total := 0
-	i<|>f ready {
-		when ODIN_DEBUG {
-			work()
-		}
-		total = 1
-	}
-	return total
+	if !ready {
+		return total
+	}
+	when ODIN_DEBUG {
+		work()
+	}
+	total = 1
+	return total
 }

 work :: proc() {}
`)
}

@(test)
invert_if_keeps_a_comment_of_the_brace_with_its_code :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(items: []int) {
 	for item in items {
-		i<|>f item < 0 { // the odd ones
-			report(item)
-			continue
-		}
-		use(item)
+		if item >= 0 {
+			use(item)
+		} else { // the odd ones
+			report(item)
+		}
 	}
 }
`)
}

@(test)
invert_if_does_not_repeat_a_return_after_a_when_that_always_returns :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 equal :: proc(ready: bool) -> bool {
-	i<|>f ready {
-		when ODIN_DEBUG {
-			return true
-		} else {
-			return false
-		}
-	}
-	return false
+	if !ready {
+		return false
+	}
+	when ODIN_DEBUG {
+		return true
+	} else {
+		return false
+	}
 }
`)
}

@(test)
invert_if_keeps_the_return_with_a_defer_of_the_body :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool) -> (n: int) {
-	i<|>f !ready {
-		defer n += 1
+	if ready {
+		work()
 		return
 	}
-	work()
+	defer n += 1
 	return
 }
`)
}

@(test)
invert_if_keeps_the_return_after_a_deferred_call_that_follows :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(ready: bool, x: int) -> int {
 	switch x {
 	case 1:
-		i<|>f ready {
-			return total
-		}
-		guard()
-		return total
+		if !ready {
+			guard()
+			return total
+		}
+		return total
 	}
 	return x
 }

 total: int

 reset :: proc() { total = 0 }

 @(deferred_none = reset)
 guard :: proc() -> bool { return true }
`)
}

@(test)
invert_if_trades_places_of_two_jumps :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 ready :: proc(ok: bool) -> bool {
-	i<|>f !ok {
-		return false
+	if ok {
+		return true
 	}
-	return true
+	return false
 }
`)
}

@(test)
invert_if_sees_or_break_leave_a_switch :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 g :: proc(i: int) -> (int, bool) { return i, i > 1 }

 run :: proc(c: bool, v: int) {
 	for i in 0 ..< 3 {
-		i<|>f c {
-			switch v {
-			case 1:
-				x := g(i) or_break
-				use(x)
-				return
-			case:
-				return
-			}
+		if !c {
+			break
 		}
+		switch v {
+		case 1:
+			x := g(i) or_break
+			use(x)
+			return
+		case:
+			return
+		}
 		break
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 g :: proc(i: int) -> (int, bool) { return i, i > 1 }

 run :: proc(c: bool, v: int) {
 	for i in 0 ..< 3 {
-		i<|>f c {
-			break
+		if !c {
+			switch v {
+			case 1:
+				x := g(i) or_break
+				use(x)
+				return
+			case:
+				return
+			}
+		} else {
+			break
 		}
-		switch v {
-		case 1:
-			x := g(i) or_break
-			use(x)
-			return
-		case:
-			return
-		}
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 Value :: union { int, f32 }

 g :: proc(i: int) -> (int, bool) { return i, i > 1 }

 run :: proc(c: bool, v: Value) {
 	for {
-		i<|>f c {
-			switch w in v {
-			case int:
-				use(g(w) or_break)
-				return
-			case:
-				return
-			}
+		if !c {
+			break
 		}
+		switch w in v {
+		case int:
+			use(g(w) or_break)
+			return
+		case:
+			return
+		}
 		break
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c, d: bool, v: int) {
 	for {
-		i<|>f c {
-			switch v {
-			case 1:
-				if d {
-					break
-				}
-				return
-			case:
-				return
-			}
+		if !c {
+			break
 		}
+		switch v {
+		case 1:
+			if d {
+				break
+			}
+			return
+		case:
+			return
+		}
 		break
 	}
 }
`)
}

@(test)
invert_if_knows_that_a_labelled_if_can_be_left :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c, a: bool) -> int {
-	i<|>f c {
-		check: if a {
-			break check
-		} else {
-			return 1
-		}
+	if !c {
+		return 2
+	}
+	check: if a {
+		break check
+	} else {
+		return 1
 	}
 	return 2
 }
`)
}

@(test)
invert_if_sees_deferred_calls_behind_aliases_and_groups :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INVERT, "'alias' runs more code", `
package game

finish :: proc(n: int) {}
@(deferred_in = finish)
scope :: proc(n: int) -> bool { return true }
plain :: proc(s: string) -> bool { return true }
alias :: scope
group :: proc{scope, plain}

run :: proc() {
	i<|>f alias(1) {
		first()
		second()
	}
}
`)
	expect_refused_refactoring(t, INVERT, "'group' runs more code", `
package game

finish :: proc(n: int) {}
@(deferred_in = finish)
scope :: proc(n: int) -> bool { return true }
plain :: proc(s: string) -> bool { return true }
alias :: scope
group :: proc{scope, plain}

run :: proc() {
	i<|>f group(1) {
		first()
		second()
	}
}
`)
	expect_refused_refactoring(t, INVERT, "'defer'", `
package game

finish :: proc(n: int) {}
@(deferred_in = finish)
scope :: proc(n: int) -> bool { return true }
plain :: proc(s: string) -> bool { return true }
alias :: scope
group :: proc{scope, plain}

run :: proc(c: bool) -> int {
	x := 1
	i<|>f c {
		alias(1)
		x = 2
	}
	return x
}
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 finish :: proc(n: int) {}
 @(deferred_in = finish)
 scope :: proc(n: int) -> bool { return true }

 run :: proc(c: bool) -> int {
 	x := 1
-	i<|>f c {
-		f := scope
-		f(x)
-	}
+	if !c {
+		return x
+	}
+	f := scope
+	f(x)
 	return x
 }
`)
}

@(test)
invert_if_knows_the_calls_that_never_return :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) -> int {
-	i<|>f c {
-		log()
-		unreachable()
+	if !c {
+		return 3
 	}
-	return 3
+	log()
+	unreachable()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 import "base:intrinsics"

 run :: proc(c: bool) -> int {
-	i<|>f c {
-		intrinsics.trap()
+	if !c {
+		return 3
 	}
-	return 3
+	intrinsics.trap()
 }
`)
	expect_no_code_action(t, INVERT, `
package game

stop :: proc() -> ! {
	i<|>f c {
		log()
		log()
	}
}
`)
}

@(test)
invert_if_takes_an_unknown_name_as_unsafe :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INVERT, "cannot tell what 'guard' calls", `
package game

import "nowhere:nope"

run :: proc(lock: ^int) {
	i<|>f nope.guard(lock) {
		first()
		second()
	}
}
`)
	expect_refused_refactoring(t, INVERT, "cannot tell what 'mystery' calls", `
package game

run :: proc(c: bool) -> int {
	i<|>f c {
		mystery()
	}
	return 3
}
`)
}

@(test)
invert_if_resolves_a_file_for_another_target :: proc(t: ^testing.T) {
	lock := `
=== game/lock_windows.odin
package game

Mutex :: struct {}
unlock :: proc(m: ^Mutex) {}
@(deferred_in = unlock)
lock_one :: proc(m: ^Mutex) -> bool { return true }
guard :: proc{lock_one}
`
	expect_refused_refactoring(t, INVERT, "'guard' runs more code", strings.concatenate({`
=== game/game_windows.odin
package game

lock: Mutex

first :: proc() {}
second :: proc() {}

update :: proc() {
	i<|>f guard(&lock) {
		first()
		second()
	}
}
`, lock}, context.temp_allocator))
	expect_refactoring(t, title = INVERT, diff = `
=== game/game_windows.odin
 package game

 import "core:os"

 count :: proc(ready: bool) -> int {
-	i<|>f ready {
-		os.exit(1)
+	if !ready {
+		return 3
 	}
-	return 3
+	os.exit(1)
 }
`)
	other_os := ".Linux" if ODIN_OS == .Windows else ".Windows"
	source, _ := strings.replace_all(`
=== game/game.odin
package game

first :: proc() {}
finish :: proc(p: ^int) {}
@(deferred_in = finish)
scope :: proc(p: ^int) {}

when ODIN_OS == OTHER_OS {
	inside :: proc() -> int {
		n := 1
		i<|>f n == 1 {
			scope(&n)
			first()
		}
		return n
	}
}
`, "OTHER_OS", other_os, context.temp_allocator)
	expect_refused_refactoring(t, INVERT, "a 'defer' in the body would run after the result", source)
}

@(test)
invert_if_offers_nothing_that_begins_with_an_empty_branch :: proc(t: ^testing.T) {
	expect_no_code_action(t, INVERT, `
package game

run :: proc(name: string) {
	total := 0
	i<|>f name != "" {
		total += len(name)
	}
	use(total)
}
`)
	expect_no_code_action(t, INVERT, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
	}
	work()
}
`)
	expect_no_code_action(t, INVERT, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
		work()
	} else {
	}
}
`)
	expect_no_code_action(t, INVERT, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
		return
	}
}
`)
	expect_no_code_action(t, INVERT, `
package game

run :: proc(x: int, ready: bool) {
	switch x {
	case 1:
		i<|>f ready {
			work()
		}
		fallthrough
	case:
	}
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(name: string) {
	total := 0
	i<|>f name != "" {
		total += len(name)
	}
	use(total)
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
	}
	work()
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
		work()
	} else {
	}
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
		return
	}
}
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(x: int, ready: bool) {
	switch x {
	case 1:
		i<|>f ready {
			work()
		}
		fallthrough
	case:
	}
}
`)
}

@(test)
invert_if_moves_the_rest_into_the_other_branch_when_the_body_leaves :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(names: []string) {
 	total := 0
 	for name in names {
-		i<|>f name == "" {
+		if name != "" {
+			total += 1
+		} else {
 			total += 100
 			break
 		}
-		total += 1
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) {
-	i<|>f c {
+	if !c {
+		log()
+	} else {
 		panic("x")
 	}
-	log()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool, items: []int) {
 	outer: for {
 		for item in items {
-			i<|>f c {
+			if !c {
+				use(item)
+			} else {
 				continue outer
 			}
-			use(item)
 		}
 	}
 }
`)
	expect_refused_refactoring(t, INVERT, "shadow", `
package game

run :: proc(m: map[string]int, k: string) -> int {
	i<|>f v, ok := m[k]; ok {
		return v
	}
	v := 5
	use(v)
	return v
}
`)
	expect_refused_refactoring(t, INVERT, "shadow", `
package game

run :: proc(m: map[string]int, k: string) -> int {
	i<|>f v, ok := m[k]; ok {
		return v
	}
	for v in 0 ..< 3 {
		use(v)
	}
	return 0
}
`)
	expect_refused_refactoring(t, INVERT, "would no longer see", `
package game

run :: proc(ready: bool) {
	when ODIN_DEBUG {
		i<|>f ready {
			return
		}
		y := 1
		use(y)
	}
	use(y)
}
`)
}

@(test)
invert_if_leaves_early_without_the_return_at_the_end :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) {
 	start()
-	i<|>f c {
-		log()
-		return
+	if !c {
+		return
 	}
+	log()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) {
 	for {
-		i<|>f c {
-			log()
-			continue // again
+		if !c {
+			continue
 		}
+		log()
+		// again
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) {
 	start()
-	i<|>f c {
-		log()
+	if !c {
+		return
 	}
+	log()
 }
`)
}

@(test)
invert_if_counts_the_end_of_a_case_as_leaving_it :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(x: int, c: bool) {
 	switch x {
 	case 1:
-		i<|>f c {
-			break
+		if !c {
+			log()
 		}
-		log()
 	}
 	done()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(x: int, c: bool) {
 	switch x {
 	case 1:
-		i<|>f !c {
-			log()
+		if c {
+			break
 		}
+		log()
 	}
 	done()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 Value :: union { int }

 run :: proc(v: Value, c: bool) {
 	out: switch w in v {
 	case int:
-		i<|>f c {
-			break out
+		if !c {
+			use(w)
 		}
-		use(w)
 	}
 	done()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(x: int, c: bool) {
 	switch x {
 	case 1:
-		i<|>f c {
-			log()
-			break
+		if !c {
+			break
 		}
+		log()
 	}
 	done()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(x: int, c: bool) {
 	switch x {
 	case 1:
 		{
-			i<|>f c {
-				break
+			if !c {
+				first()
+			} else {
+				break
 			}
-			first()
 		}
 		second()
 	}
 }
`)
}

@(test)
invert_if_offers_to_swap_beside_leaving_early_where_there_is_an_else :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) {
-	i<|>f c {
-		first()
-		second()
-	} else {
+	if !c {
 		return
 	}
+	first()
+	second()
 }
`)
	expect_refactoring(t, title = SWAP, diff = `
 package game

 run :: proc(c: bool) {
-	i<|>f c {
+	if !c {
+		return
+	} else {
 		first()
 		second()
-	} else {
-		return
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(c: bool) -> (n: int) {
-	i<|>f c {
-		n = 1
-		return n
-	} else {
-		return 2
+	if !c {
+		return 2
 	}
+	n = 1
+	return n
 }
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(c: bool) {
	i<|>f c {
		first()
	} else {
		second()
	}
}
`)
	expect_refused_refactoring(t, INVERT, "'defer'", `
package game

run :: proc(c: bool) {
	i<|>f c {
		defer first()
		second()
	} else {
		return
	}
	third()
}
`)
}

@(test)
invert_if_moves_do_jumps :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(c: bool) {
 	for {
-		i<|>f c do continue
-		first()
-		second()
+		if !c {
+			first()
+			second()
+		}
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(c: bool) {
 	for {
-		i<|>f c do continue
-		else do first()
+		if !c do first()
+		else do continue
 		second()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(c: bool) {
 	for {
-		i<|>f c do first()
-		else do continue
+		if !c do continue
+		first()
 		second()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(x: int, c: bool) {
 	switch x {
 	case 1:
-		i<|>f c do break
-		first()
+		if !c do first()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(c: bool) {
 	for {
-		i<|>f c do break
-		continue
+		if !c do continue
+		break
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(c: bool) {
-	i<|>f c do return // why
-	first()
-	second()
+	if !c {
+		first()
+		second()
+	} // why
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(c: bool) {
 	for {
-		i<|>f c do continue
-		x := 1
+		if !c {
+			x := 1
+		}
 	}
 }
`)
	expect_no_code_action(t, SWAP, `
package game

run :: proc(a, b: bool) {
	if a do if b {
		i<|>f b do first()
	}
}
`)
}

@(test)
invert_if_leaves_no_blank_line_behind_the_new_brace :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) {
-	i<|>f c {
-		return
-	}
-
-	first()
-
-	second()
+	if !c {
+		first()
+
+		second()
+	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool) {
 	for {
-		i<|>f c {
-			done()
-			continue
+		if !c {
+			first()
+		} else {
+			done()
 		}
-
-		first()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 count :: proc(c: bool) -> int {
-	i<|>f c {
-		return 1
+	if !c {
+		first()
+		return 2
 	}
-
-	first()
-	return 2
+	return 1
 }
`)
}

@(test)
invert_if_keeps_braces_on_lines_of_their_own :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(a, b: bool)
 {
-	i<|>f a
+	if !a
 	{
-		first()
+		if b
+		{
+			second()
+		}
 	}
-	else if b
+	else
 	{
-		second()
+		first()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}

 run :: proc(a, b: bool)
 {
 	if a
 	{
 		first()
 	}
-	else i<|>f b
+	else
 	{
-		first()
+		if !b
+		{
+			return
+		}
 		first()
+		first()
 	}
 }
`)
}

@(test)
invert_if_keeps_directives_in_front_of_what_they_mark :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 yes :: #force_inline proc() -> bool { return true }

 run :: proc() {
-	i<|>f #force_inline yes() {
-		first()
-	}
+	if !#force_inline yes() {
+		return
+	}
+	first()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 yes :: proc() -> bool { return true }

 run :: proc() {
-	i<|>f !#force_no_inline yes() {
-		first()
-	}
+	if #force_no_inline yes() {
+		return
+	}
+	first()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 yes :: proc() -> bool { return true }

 run :: proc(a: bool) {
-	i<|>f a && #force_inline yes() {
-		first()
-	}
+	if !a || !#force_inline yes() {
+		return
+	}
+	first()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}

 run :: proc(c: bool, xs: []int) -> int {
-	i<|>f c {
-		first()
+	if !c {
+		#no_bounds_check return xs[1]
 	}
+	first()
 	#no_bounds_check return xs[1]
 }
`)
}

@(test)
invert_if_compares_lengths_and_unsigned_numbers_with_zero_like_a_person :: proc(t: ^testing.T) {
	conditions := [][2]string {
		{"len(list) > 0", "len(list) == 0"},
		{"len(list) == 0", "len(list) > 0"},
		{"len(list) != 0", "len(list) == 0"},
		{"len(list) <= 0", "len(list) > 0"},
		{"0 < cap(list)", "0 == cap(list)"},
		{"0 == cap(list)", "0 < cap(list)"},
		{"n > 0", "n == 0"},
		{"n == 0", "n > 0"},
		{"i > 0", "i <= 0"},
		{"i == 0", "i != 0"},
		{"len(list) > 1", "len(list) <= 1"},
	}
	for condition in conditions {
		before := strings.concatenate({"package game\n\nrun :: proc(list: [dynamic]int, n: uint, i: int) {\n\ti<|>f ", condition[0], " {\n\t\tfirst()\n\t}\n}\n"}, context.temp_allocator)
		expected := strings.concatenate({"package game\n\nrun :: proc(list: [dynamic]int, n: uint, i: int) {\n\tif ", condition[1], " {\n\t\treturn\n\t}\n\tfirst()\n}\n"}, context.temp_allocator)
		actual := testkit.code_after_refactoring(t, INVERT, before)
		testing.expectf(t, actual == expected, "%q should become %q:\n%s", condition[0], condition[1], actual)
	}
}

@(test)
invert_if_does_not_flip_a_comparison_it_cannot_know :: proc(t: ^testing.T) {
	declarations := []string {
		"when ODIN_OS == .Windows { Real :: f32 } else { Real :: int }\nrun :: proc(a: Real) {\n\ti<|>f a < 1 {\n",
		"when ODIN_OS == .Windows { Real :: f32 } else { Real :: int }\nrun :: proc(a: Real, n: int) {\n\ti<|>f a < 1 {\n",
		"when ODIN_OS == .Windows { limit :: f32(1) } else { limit :: int(1) }\nrun :: proc() {\n\ti<|>f limit < 1 {\n",
		"run :: proc(a: $T) {\n\ti<|>f a < 1 {\n",
		"run :: proc() {\n\ti<|>f a < b {\n",
	}
	for declaration in declarations {
		source := strings.concatenate({"package game\n\n", declaration, "\t\tfirst()\n\t}\n}\n"}, context.temp_allocator)
		actual := testkit.code_after_refactoring(t, INVERT, source)
		testing.expectf(t, strings.contains(actual, "if !(") && strings.contains(actual, " < "), "%q should keep its comparison:\n%s", declaration, actual)
	}
	expect_refactoring(t, title = INVERT, diff = `
 package game

 when ODIN_OS == .Windows { Real :: f32 } else { Real :: int }
 use :: proc(v: Real) {}

 run :: proc(values: []Real) {
 	for v in values {
-		i<|>f v < 1 {
-			use(v)
+		if !(v < 1) {
+			continue
 		}
+		use(v)
 	}
 }
`)
}

@(test)
invert_if_keeps_parentheses_that_braces_need :: proc(t: ^testing.T) {
	conditions := [][2]string {
		{"p == (Point{}) || flag", "p != (Point{}) && !flag"},
		{"!(p == Point{})", "(p == Point{})"},
		{"(flag && other) || third", "(!flag || !other) && !third"},
		{"!(a && b) || c", "a && b && !c"},
	}
	for condition in conditions {
		before := strings.concatenate({"package game\n\nPoint :: struct { x: int }\n\nrun :: proc(p: Point, flag, other, third, a, b, c: bool) {\n\ti<|>f ", condition[0], " {\n\t\tfirst()\n\t}\n}\n"}, context.temp_allocator)
		expected := strings.concatenate({"package game\n\nPoint :: struct { x: int }\n\nrun :: proc(p: Point, flag, other, third, a, b, c: bool) {\n\tif ", condition[1], " {\n\t\treturn\n\t}\n\tfirst()\n}\n"}, context.temp_allocator)
		actual := testkit.code_after_refactoring(t, INVERT, before)
		testing.expectf(t, actual == expected, "%q should become %q:\n%s", condition[0], condition[1], actual)
	}
}

@(test)
invert_if_refuses_what_a_move_would_change :: proc(t: ^testing.T) {
	refusals := [][2]string {
		{"'using'", "run :: proc(ready: bool, p: ^Point) {\n\ti<|>f ready {\n\t\tusing q := p^\n\t\tuse(q)\n\t}\n}\n"},
		{"'context'", "run :: proc(ready: bool) -> int {\n\ti<|>f ready {\n\t\tcontext.user_index = 1\n\t}\n\treturn make_number()\n}\n"},
		{"'defer'", "run :: proc(ready: bool, total: int) -> int {\n\ti<|>f ready {\n\t\tdefer work()\n\t}\n\treturn -total\n}\n"},
		{"may already name something", "run :: proc(using p: ^Point, ready: bool) {\n\ti<|>f ready {\n\t\tx := 1\n\t\tuse(x)\n\t}\n}\n"},
		{"'v' is already declared", "Value :: union { int }\nrun :: proc(u: Value, ready: bool) {\n\tswitch v in u {\n\tcase int:\n\t\ti<|>f ready {\n\t\t\tv := 2\n\t\t\tuse(v)\n\t\t}\n\t}\n}\n"},
		{"'y' is already declared", "run :: proc(y: int) {\n\ti<|>f y > 0 {\n\t\ty := 2\n\t\tuse(y)\n\t}\n}\n"},
		{"directive", "run :: proc(ready: bool) {\n\t#no_bounds_check i<|>f ready {\n\t\treturn\n\t}\n\tfirst()\n}\n"},
		{"shadow", "K :: 1\nrun :: proc(ready: bool) {\n\ti<|>f v := K; ready {\n\t\treturn\n\t}\n\tv := 2\n\tuse(v)\n}\n"},
		{"the constant 'X'", "X :: 1\nrun :: proc(ready: bool) {\n\tuse(X)\n\ti<|>f ready {\n\t\treturn\n\t}\n\tX :: 2\n\tuse(X)\n}\n"},
	}
	for refusal in refusals {
		expect_refused_refactoring(t, INVERT, refusal[0], strings.concatenate({"package game\n\nPoint :: struct { x: int }\nmake_number :: proc() -> int { return context.user_index }\nuse :: proc(x: int) {}\nwork :: proc() {}\nfirst :: proc() {}\n", refusal[1]}, context.temp_allocator))
	}
}

@(test)
invert_if_continues_an_unrolled_loop_like_any_other :: proc(t: ^testing.T) {
	PLAIN :: "package game\n\nlog :: proc() {}\n\nrun :: proc() {\n\tfor i in 0 ..< 2 {\n\t\ti<|>f i > 0 {\n\t\t\tlog()\n\t\t}\n\t}\n}\n"
	unrolled, _ := strings.replace(PLAIN, "for i", "#unroll for i", 1, context.temp_allocator)
	plain := testkit.code_after_refactoring(t, INVERT, PLAIN)
	expected, _ := strings.replace(plain, "for i", "#unroll for i", 1, context.temp_allocator)
	testing.expect_value(t, testkit.code_after_refactoring(t, INVERT, unrolled), expected)
}

@(test)
invert_if_offers_no_exit_that_the_code_does_not_allow :: proc(t: ^testing.T) {
	expect_no_code_action(t, INVERT, `
package game

first :: proc() {}

run :: proc(a, b: bool) {
	if a do i<|>f b {
		first()
	}
}
`)
	expect_no_code_action(t, INVERT, `
package game

run :: proc(ready: bool) {
	i<|>f ready {
		first(
	}
}
`)
}

@(test)
invert_if_keeps_a_block_around_what_a_swap_would_uncover :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(a, b: bool) {
-	i<|>f a {
-		name: if b {
-			break name
-		}
+	if !a {
+		second()
 	} else {
-		second()
+		name: if b {
+			break name
+		}
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 first :: proc() {}
 second :: proc() {}

 run :: proc(a, b: bool) {
-	i<|>f a {
-		#no_bounds_check if b {
-			first()
-		}
+	if !a {
+		second()
 	} else {
-		second()
+		#no_bounds_check if b {
+			first()
+		}
 	}
 }
`)
}

@(test)
invert_if_stops_at_a_loop_label_that_is_not_its_own :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 run :: proc(c: bool, xs: []int) {
 	outer: for {
 		inner: for x in xs {
-			i<|>f c {
-				continue inner
+			if !c {
+				use(x)
 			}
-			use(x)
 		}
 	}
 }
`)
}

@(test)
invert_if_sends_no_refusal_to_an_editor_that_cannot_show_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.lacks_disabled_actions = true
	files, _ := testkit.parse_project("package game\n\nrun :: proc(ready: bool) {\n\tcheck: if ready {\n\t\tfirst()\n\t}\n}\n")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_no_code_action(client, INVERT, `
package game

run :: proc(ready: bool) {
	check: i<|>f ready {
		first()
	}
}
`)
}

@(test)
invert_if_keeps_a_named_result_written_before_the_defers_that_read_it :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 log :: proc(x: int) {}

 count :: proc(ready: bool) -> (total: int) {
-	i<|>f !ready {
-		defer log(total)
-		return 5
+	if ready {
+		total = 1
+		return 5
 	}
-	total = 1
+	defer log(total)
 	return 5
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 log :: proc(x: int) {}

 count :: proc(ready: bool) -> (total: int) {
-	i<|>f !ready {
-		return 5
+	if ready {
+		defer log(total)
+		total = 1
+		return 5
 	}
-	defer log(total)
-	total = 1
 	return 5
 }
`)
	expect_refused_refactoring(t, INVERT, "'defer'", `
package game

log :: proc(x: int) {}

count :: proc(ready: bool) -> (total: int) {
	i<|>f ready {
		defer log(total)
		total = 1
	}
	return 5
}
`)
}

@(test)
invert_if_tells_a_jump_out_of_the_loop_from_the_end_of_a_case :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 work :: proc() {}

 run :: proc(x: int, c: bool) {
 	outer: for {
 		switch x {
 		case 1:
-			i<|>f c {
+			if !c {
+				work()
+			} else {
 				break outer
 			}
-			work()
 		}
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 work :: proc() {}

 run :: proc(x: int, c: bool) {
 	chosen: switch x {
 	case 1:
-		i<|>f c {
-			break chosen
+		if !c {
+			work()
 		}
-		work()
 	}
 }
`)
}

@(test)
invert_if_offers_no_trade_of_a_single_jump_for_another :: proc(t: ^testing.T) {
	expect_no_code_action(t, INVERT, `
package game

run :: proc(c: bool) {
	for {
		i<|>f c {
			break
		}
	}
}
`)
}

@(test)
invert_if_knows_a_constant_behind_a_sign :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 work :: proc() {}

 count :: proc(ready: bool) -> int {
-	i<|>f ready {
-		defer work()
-		work()
+	if !ready {
+		return -1
 	}
+	defer work()
+	work()
 	return -1
 }
`)
}

@(test)
invert_if_keeps_the_keyword_apart_from_its_condition :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 work :: proc() {}

 run :: proc(a, b: int) {
-	i<|>f(a < 1 && b < 2){
-		work()
+	if a >= 1 || b >= 2 {
+		return
 	}
+	work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game

 work :: proc() {}

 run :: proc(ready: bool) {
-	i<|>f!ready {
-		work()
+	if ready {
+		return
 	}
+	work()
 }
`)
}

@(test)
invert_if_keeps_else_apart_from_a_branch_written_with_do :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(ready: bool) {
 	total, other := 0, 1
-	i<|>f ready {work()}else do total = other
+	if !ready { total = other } else {work()}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(ready: bool) {
-	i<|>f ready {
-		work()
-	} else do rest()
+	if !ready { rest() } else {
+		work()
+	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(ready: bool) {
-	i<|>f ready do work()
-	else do rest()
+	if !ready do rest()
+	else do work()
 }
`)
}

@(test)
invert_if_keeps_words_apart_where_nothing_separated_them :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(ready: bool) {
-	i<|>f(ready){
+	if !ready {
+		rest()
+	}else{
 		work()
-	}else{
-		rest()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(ready: bool) {
-	i<|>f(ready)do work()
+	if !ready do return
+	work()
 }
`)
	expect_refactoring(t, title = "Invert when", diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc() {
-	w<|>hen(ODIN_DEBUG){
+	when !ODIN_DEBUG {
+		rest()
+	} else {
 		work()
-	} else {
-		rest()
 	}
 }
`)
}

@(test)
invert_if_leaves_no_code_behind_a_return_that_moves :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 work :: proc() {}

 run :: proc(n: int) {
-	i<|>f n != 3 {
-		return
+	if n == 3 {
+		work()
+		return
 	} else {
-		work()
 		return
 	}
 	defer work()
 }
`)
}

@(test)
invert_if_leaves_no_code_behind_a_loop_jump_or_a_panic_that_moves :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(n: int) {
 	for {
-		i<|>f n != 3 {
-			continue
+		if n == 3 {
+			work()
+			break
 		} else {
-			work()
-			break
+			continue
 		}
 		defer work()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(n: int) {
-	i<|>f n != 3 {
-		return
+	if n == 3 {
+		work()
+		panic("three")
 	} else {
-		work()
-		panic("three")
+		return
 	}
 	defer work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(ready: bool, n: int) {
 	if ready {
 		return
-	} else i<|>f n != 3 {
-		return
-	} else {
-		work()
-		return
+	} else {
+		if n == 3 {
+			work()
+			return
+		}
+		return
 	}
 	defer work()
 }
`)
}

@(test)
invert_if_moves_a_parameter_that_shadows_itself :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game

 work :: proc(n: int) {}

 run :: proc(ready: bool, n: int) {
-	i<|>f ready {
-		n := n
-		n += 1
-		work(n)
+	if !ready {
+		return
 	}
+	n := n
+	n += 1
+	work(n)
 }
`)
}

@(test)
invert_if_lets_only_a_parameter_be_shadowed_by_itself :: proc(t: ^testing.T) {
	refused := []struct {
		reason, code: string,
	} {
		{"'n' is already declared", "count :: proc(ready: bool) -> (n: int) {\n\ti<|>f ready {\n\t\tn := n\n\t\tuse(n)\n\t}\n\treturn\n}\n"},
		{"'n' is already declared", "run :: proc(ready: bool, n: int) {\n\ti<|>f ready {\n\t\tn := n + 1\n\t\tuse(n)\n\t}\n}\n"},
		{"'n' is already declared", "run :: proc(ready: bool, n: int) {\n\tn := n\n\tuse(n)\n\ti<|>f ready {\n\t\tn := n\n\t\tuse(n)\n\t}\n}\n"},
		{"uses another 'n'", "run :: proc(ready: bool, n: int) -> int {\n\ti<|>f ready {\n\t\tn := n\n\t\tn += 1\n\t\tuse(n)\n\t}\n\treturn n\n}\n"},
	}
	for entry in refused {
		expect_refused_refactoring(t, INVERT, entry.reason, strings.concatenate({"package game\n\nuse :: proc(v: int) {}\n\n", entry.code}))
	}
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 use :: proc(v, w: int) {}
 
 run :: proc(ready: bool, n: int) {
-	i<|>f ready {
-		a, n: int = 1, (n)
-		use(a, n)
+	if !ready {
+		return
 	}
+	a, n: int = 1, (n)
+	use(a, n)
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 use :: proc(v: int) {}
 
 run :: proc(n: int) {
-	i<|>f n := n; n > 0 {
-		use(n)
+	n := n
+	if n <= 0 {
+		return
 	}
+	use(n)
 }
`)
}

@(test)
invert_if_looks_again_where_a_shorter_way_reaches_further :: proc(t: ^testing.T) {
	CHAIN :: "package game\n\nwhen ODIN_OS == .Windows { get :: proc() -> f32 { return 0 } } else { get :: proc() -> int { return 0 } }\nrun :: proc() {\n\tv1 := get()\n\tv2 := v1\n\tv3 := v2\n\tv4 := v3\n\tv5 := v4\n\ti<|>f "
	conditions := []string{"v5 + v3 < 1", "v3 + v5 < 1", "v5 + v5 + v3 < 1"}
	for condition in conditions {
		for _ in 0 ..< 8 {
			source := strings.concatenate({CHAIN, condition, " {\n\t\tfirst()\n\t}\n}\n"}, context.temp_allocator)
			actual := testkit.code_after_refactoring(t, INVERT, source)
			testing.expectf(t, strings.contains(actual, "if !("), "%q should keep its comparison:\n%s", condition, actual)
		}
	}
}

@(test)
invert_if_keeps_else_from_binding_to_an_if_that_moves_in_front_of_it :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(c, d: bool) {
-	i<|>f c {
-		work()
-	}
-	else do if d do rest()
+	if !c { if d do rest() }
+	else {
+		work()
+	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(c, d: bool) {
-	i<|>f c do work()
-	else do for d do if c do rest()
+	if !c { for d do if c do rest() }
+	else do work()
 }
`)
	expect_refactoring(t, title = "Invert when", diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc() {
-	w<|>hen ODIN_DEBUG do work()
-	else do when ODIN_TEST do rest()
+	when !ODIN_DEBUG { when ODIN_TEST do rest() }
+	else do work()
 }
`)
}

@(test)
invert_if_keeps_the_else_that_closes_it_in_front_of_another_else :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(c, d: bool) {
-	if d do i<|>f c { } else { work() }
+	if d do if !c { work() } else { }
 	else do rest()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(c, d, e: bool) {
-	if d do i<|>f c {
-		if e {
-			work()
-		}
+	if d do if !c {
+		rest()
 	} else {
-		rest()
+		if e {
+			work()
+		}
 	}
 	else do rest()
 }
`)
}

@(test)
invert_if_keeps_what_is_set_up_in_a_when_until_the_end_of_its_scope :: proc(t: ^testing.T) {
	refused := []struct {
		reason, code: string,
	} {
		{"'defer'", "run :: proc(c: bool) {\n\twhen true {\n\t\ti<|>f c {\n\t\t\treturn\n\t\t}\n\t\tdefer use(1)\n\t\tuse(2)\n\t}\n\tuse(3)\n}\n"},
		{"'context'", "run :: proc(c: bool) {\n\twhen true {\n\t\ti<|>f c {\n\t\t\treturn\n\t\t}\n\t\tcontext.user_index = 5\n\t}\n\tuse(context.user_index)\n}\n"},
		{"'using'", "S :: struct { a: int }\nrun :: proc(c: bool, s: S) {\n\twhen true {\n\t\ti<|>f c {\n\t\t\treturn\n\t\t}\n\t\tusing s\n\t}\n\tuse(3)\n}\n"},
		{"'defer'", "leave :: proc() {}\n@(deferred_none = leave)\nscope :: proc() {}\nrun :: proc(c: bool) {\n\twhen true {\n\t\ti<|>f c {\n\t\t\treturn\n\t\t}\n\t\tscope()\n\t}\n\tuse(3)\n}\n"},
		{"'defer'", "run :: proc(values: []int) {\n\tfor v in values {\n\t\twhen true {\n\t\t\ti<|>f v == 1 {\n\t\t\t\tcontinue\n\t\t\t}\n\t\t\tdefer use(v)\n\t\t\tuse(2)\n\t\t}\n\t\tuse(3)\n\t}\n}\n"},
	}
	for entry in refused {
		expect_refused_refactoring(t, INVERT, entry.reason, strings.concatenate({"package game\n\nuse :: proc(v: int) {}\n\n", entry.code}))
	}
}

@(test)
invert_if_lets_no_name_of_a_body_reach_past_its_when :: proc(t: ^testing.T) {
	refused := []struct {
		reason, code: string,
	} {
		{"uses another 'x'", "run :: proc(x: int, c: bool) {\n\twhen true {\n\t\ti<|>f c {\n\t\t\tx := x\n\t\t\tuse(x)\n\t\t} else {\n\t\t\treturn\n\t\t}\n\t}\n\tuse(x)\n}\n"},
		{"uses another 'total'", "total := 7\nrun :: proc(c: bool) {\n\twhen true {\n\t\ti<|>f c {\n\t\t\ttotal := 2\n\t\t\tuse(total)\n\t\t} else {\n\t\t\treturn\n\t\t}\n\t}\n\tuse(total)\n}\n"},
		{"uses another 'x'", "run :: proc(c: bool) {\n\tx := 1\n\t{\n\t\twhen true {\n\t\t\twhen true {\n\t\t\t\ti<|>f c {\n\t\t\t\t\tx := 2\n\t\t\t\t\tuse(x)\n\t\t\t\t} else {\n\t\t\t\t\treturn\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t\tuse(x)\n\t}\n}\n"},
	}
	for entry in refused {
		expect_refused_refactoring(t, INVERT, entry.reason, strings.concatenate({"package game\n\nuse :: proc(v: int) {}\n\n", entry.code}))
	}
}

@(test)
invert_if_shares_no_last_line_past_a_using :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 S :: struct { total: int }
 total := 7
 use :: proc(v: int) {}
 
 run :: proc(c: bool, s: S) -> int {
 	{
-		i<|>f c {
-			return total
+		if !c {
+			using s
+			use(total)
+			return total
 		}
-		using s
-		use(total)
 		return total
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 S :: struct { total: int }
 total := 7
 use :: proc(v: int) {}
 
 run :: proc(c: bool, s: S) -> int {
 	{
-		i<|>f c {
+		if !c {
+			use(2)
+			return total
+		} else {
 			using s
 			use(total)
 			return total
 		}
-		use(2)
-		return total
 	}
 }
`)
}

@(test)
invert_if_does_not_trade_a_zero_test_where_the_sign_differs_per_target :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 when #config(ALT, false) { Num :: i32 } else { Num :: u32 }
 work :: proc() {}
 
 run :: proc(x: Num) {
-	i<|>f x == 0 {
-		work()
+	if x != 0 {
+		return
 	}
+	work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 when #config(ALT, false) { Num :: i32 } else { Num :: u32 }
 work :: proc() {}
 
 run :: proc(x: Num) {
-	i<|>f x > 0 {
-		work()
+	if !(x > 0) {
+		return
 	}
+	work()
 }
`)
}

@(test)
invert_if_keeps_a_comment_over_several_lines_whole_beside_a_brace :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c {
-		work()
+	if !c {
+		return
 	} /* a
 	b */
+	work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c { /* a
+	if !c { /* a
 	b */
-		work()
+		return
 	}
+	work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c {
-		return
+	if !c {
+		work()
 	} /* a
 	b */
-	work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c {
-		work()
-		return /* a
-		b */
+	if !c {
+		return
 	}
+	work()
+	/* a
+	b */
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool, n: int) {
 	switch n {
 	case 1:
-		i<|>f c {
-			return
+		if !c {
+			work() /* a
+			b */
 		}
-		work() /* a
-		b */
 	case:
 		work()
 	}
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c {
-		work()
+	if !c {
 		return
 	} /* a
 	b */
+	work()
 	return
 }
`)
}

@(test)
invert_if_copies_no_return_into_reach_of_an_earlier_name_of_its_chain :: proc(t: ^testing.T) {
	refused := []string {
		"run :: proc(x: int, a, c: bool) -> int {\n\tif x := x + 100; a {\n\t\tuse(x)\n\t} else i<|>f c {\n\t\tuse(2)\n\t}\n\treturn x\n}\n",
		"run :: proc(x: int, a, b, c: bool) -> int {\n\tif a {\n\t\tuse(1)\n\t} else if x := x + 100; b {\n\t\tuse(x)\n\t} else i<|>f c {\n\t\tuse(2)\n\t}\n\treturn x\n}\n",
		"run :: proc(a, c: bool) -> (x: int) {\n\tif x := 100; a {\n\t\tuse(x)\n\t} else i<|>f c {\n\t\tuse(2)\n\t}\n\treturn\n}\n",
	}
	for code in refused {
		expect_refused_refactoring(t, INVERT, "uses 'x', which an earlier 'if' declares", strings.concatenate({"package game\n\nuse :: proc(v: int) {}\n\n", code}))
	}
}

@(test)
invert_if_finds_the_do_of_a_branch_past_a_comment_that_says_do :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 rest :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c do /* do it */ work()
+	if !c do rest()
-	else do rest()
+	else do /* do it */ work()
 }
`)
}

@(test)
invert_if_sees_a_fallthrough_inside_a_when :: proc(t: ^testing.T) {
	expect_no_code_action(t, INVERT, `
package game

use :: proc(v: int) {}

run :: proc(n: int, c: bool) {
	switch n {
	case 1:
		i<|>f c {
			break
		}
		use(1)
		when true {
			fallthrough
		}
	case:
		use(2)
	}
}
`)
}

@(test)
invert_if_counts_the_names_of_a_foreign_block :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INVERT, "'puts' is already declared", `
package game

foreign import libc "system:c"

use :: proc(v: int) {}

run :: proc(c: bool) {
	puts := 1
	use(puts)
	i<|>f c {
		foreign libc {
			puts :: proc "c" (s: cstring) -> i32 ---
		}
		puts("hi")
	}
}
`)
}

@(test)
invert_if_takes_no_slashes_of_a_string_for_a_comment :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) -> string {
-	i<|>f c {
-		return "http://x"
+	if !c {
+		work()
 	}
-	work()
 	return "http://x"
 }
`)
}

@(test)
invert_if_keeps_the_comment_beside_the_brace_of_a_body_that_moves_out :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c { // about c
-		work()
-	} else {
+	if !c {
 		return
 	}
+	// about c
+	work()
 }
`)
}

@(test)
invert_if_keeps_the_comments_behind_a_jump_it_drops :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(values: []bool) {
 	for c in values {
-		i<|>f c {
-			work()
+		if !c {
 			continue
-			// why
 		}
+		work()
+		// why
 	}
 }
`)
}

@(test)
invert_if_keeps_the_comment_of_a_return_both_paths_share :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 other :: proc() {}
 
 run :: proc(c: bool) -> int {
-	i<|>f c {
+	if !c {
+		work()
+	} else {
 		other()
-		return 1 // why
+		// why
 	}
-	work()
 	return 1
 }
`)
}

@(test)
invert_if_keeps_the_comment_of_a_return_written_on_one_line :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c { return /* why */ }
-	work()
+	/* why */
+	if !c {
+		work()
+	}
 }
`)
}

@(test)
invert_if_minds_no_later_code_when_an_else_if_keeps_the_body_in_braces :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 use :: proc(v: int) {}
 
 run :: proc(a, c: bool) {
 	total := 1
 	if a {
 		use(total)
-	} else i<|>f c {
-		total := 2
-		defer use(total)
-		context.user_index = total
 	} else {
-		return
+		if !c {
+			return
+		}
+		total := 2
+		defer use(total)
+		context.user_index = total
 	}
 	use(total + context.user_index)
 }
`)
}

@(test)
invert_if_takes_no_field_or_argument_name_for_a_use :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 G :: struct { total: int }
 use :: proc(total: G) {}
 get :: proc() -> int { return 1 }
 
 run :: proc() {
-	i<|>f total := get(); total == 0 {
-		return
+	if total := get(); total != 0 {
+		use(total = G{total = 1})
+		use(G{total = 2})
 	}
-	use(total = G{total = 1})
-	use(G{total = 2})
 }
`)
	expect_refused_refactoring(t, INVERT, "uses another 'N'", `
package game

N :: 1
use :: proc(v: [3]int) {}

run :: proc(c: bool) {
	i<|>f N := 2; c {
		return
	}
	use([3]int{N = 5})
}
`)
	expect_refused_refactoring(t, INVERT, "uses another 'key'", `
package game

key := "a"
use :: proc(v: map[string]int) {}

run :: proc(c: bool) {
	i<|>f key := "b"; c {
		return
	}
	use(map[string]int{key = 1})
}
`)
}

@(test)
invert_if_allows_a_semicolon_at_the_end_of_a_line :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c {
-		return
+	if !c {
+		work();
 	}
-	work();
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c {
-		work();
+	if !c {
+		return
 	};
+	work();
 }
`)
}

@(test)
invert_if_keeps_a_block_comment_in_front_of_a_statement_it_moves :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c {
-		return
+	if !c {
+		/* note */ work()
 	}
-	/* note */ work()
 }
`)
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c: bool) {
-	i<|>f c { return }
-	/* note */ work()
+	if !c {
+		/* note */ work()
+	}
 }
`)
}

@(test)
invert_if_collapses_no_else_block_in_front_of_another_else :: proc(t: ^testing.T) {
	expect_refactoring(t, title = INVERT, diff = `
 package game
 
 work :: proc() {}
 
 run :: proc(c, d, e: bool) {
 	if d do if e {
 		work()
 	} else {
-		i<|>f c {
-			return
+		if !c {
+			work()
 		}
-		work()
 	}
 	else do work()
 }
`)
}
