package unit_tests

import "../testkit"
import "core:strings"
import "core:testing"

EXTRACT :: "Extract variable"
EXTRACT_CONSTANT :: "Extract constant"

@(test)
extract_variable_names_it_after_the_field_and_offers_to_rename_it :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, name = "hearts", diff = `
 package game
 
 Player :: struct { health: int }
 
 draw :: proc(count: int) {}
 
 run :: proc(player: Player) {
-	draw(player.hea<|>lth)
+	hearts := player.health
+	draw(hearts)
 }
`)
}

@(test)
extract_variable_is_not_kept_from_a_name_by_the_field_it_reads :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 Player :: struct { health: int }
 
 run :: proc(player: Player) {
-	total := player.hea<|>lth * 2
+	health := player.health
+	total := health * 2
 	_ = total
 }
`)
}

@(test)
extract_variable_takes_the_selected_expression :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 get_size :: proc(items: []int) -> int { return len(items) }
 draw :: proc(count: int) {}
 
 run :: proc(items: []int) {
-	draw(<sel|get_size(items)|> * 2)
+	size := get_size(items)
+	draw(size * 2)
 }
`)
}

@(test)
extract_variable_tolerates_blanks_around_the_selection :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a, b: int) -> int {
-	return (<sel| a + b |>) * 2
+	sum := a + b
+	return ( sum ) * 2
 }
`)
}

@(test)
extract_variable_writes_the_type_that_the_context_gives_a_value :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 set :: proc(level: u8) {}
 
 run :: proc() {
-	set(<sel|3|>)
+	value: u8 = 3
+	set(value)
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 Color :: enum { Red, Green }
 
 paint :: proc(color: Color) {}
 
 run :: proc() {
-	paint(<sel|.Green|>)
+	green: Color = .Green
+	paint(green)
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 Point :: struct { x, y: int }
 
 move :: proc(to: Point) {}
 
 run :: proc() {
-	move(<sel|{1, 2}|>)
+	value: Point = {1, 2}
+	move(value)
 }
`)
}

@(test)
extract_variable_leaves_the_type_out_where_the_default_is_meant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 show :: proc(text: string) {}
 
 run :: proc() {
-	show(<sel|"hello"|>)
+	text := "hello"
+	show(text)
 }
`)
}

@(test)
extract_variable_goes_before_an_if_and_adds_braces_where_needed :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a, b: int) {
-	if <sel|a + b|> > 3 {
+	sum := a + b
+	if sum > 3 {
 	}
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a, b: int) -> int {
 	if a > 1 {
 		return 1
-	} else if <sel|a + b|> > 3 {
-		return 2
+	} else {
+		sum := a + b
+		if sum > 3 {
+			return 2
+		}
 	}
 	return 0
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a, b: int) {
 	total := 0
-	if a > 0 do total += <sel|a * b|>
+	if a > 0 {
+		product := a * b
+		total += product
+	}
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 log :: proc(value: int) {}
 
 run :: proc(a, b: int) {
-	defer log(<sel|a - b|>)
+	defer {
+		difference := a - b
+		log(difference)
+	}
 }
`)
}

@(test)
extract_variable_goes_into_the_case :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 log :: proc(value: int) {}
 
 run :: proc(a, b: int) {
 	switch a {
-	case 1: log(<sel|a * b|>)
+	case 1:
+		product := a * b
+		log(product)
 	}
 }
`)
}

@(test)
extract_variable_refuses_to_take_code_out_of_a_loop_header :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "a loop evaluates it again every time", `
package game

count :: proc() -> int { return 3 }

run :: proc() {
	for i := 0; i < <sel|count()|>; i += 1 {}
}
`)
	expect_refused_refactoring(t, EXTRACT, "a loop evaluates it again every time", `
package game

count :: proc() -> int { return 3 }

run :: proc() {
	for _ in 0 ..< <sel|count()|> {}
}
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 count :: proc() -> int { return 3 }
 
 run :: proc() {
-	for _ in <sel|count()|> ..< 10 {}
+	count2 := count()
+	for _ in count2 ..< 10 {}
 }
`)
}

@(test)
extract_variable_does_not_evaluate_more_often_than_before :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "'valid' would always be called", `
package game

valid :: proc(value: int) -> bool { return value > 0 }

run :: proc(a: int) -> bool {
	return a > 0 && <sel|valid(a)|>
}
`)
	expect_refused_refactoring(t, EXTRACT, "could fail when it is not needed", `
package game

Node :: struct { value: int }

run :: proc(node: ^Node) -> int {
	return node != nil ? <sel|node.value|> : 0
}
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a, b: int) -> bool {
-	return a > 0 && <sel|b * 2 > a|>
+	condition := b * 2 > a
+	return a > 0 && condition
 }
`)
}

@(test)
extract_variable_keeps_the_order_of_calls :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "'next' is called before it", `
package game

next :: proc() -> int { return 1 }
double :: proc(value: int) -> int { return value * 2 }
use :: proc(a, b: int) {}

run :: proc() {
	use(next(), <sel|double(2)|>)
}
`)
	expect_refused_refactoring(t, EXTRACT, "'next' is called before it", `
package game

counter: int

next :: proc() -> int { counter += 1; return counter }
use :: proc(a, b: int) {}

run :: proc() {
	use(next(), <sel|counter * 2|>)
}
`)
}

@(test)
extract_variable_refuses_what_is_not_one_value :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "several values", `
package game

pair :: proc() -> (int, int) { return 1, 2 }

run :: proc() {
	a, b := <sel|pair()|>
}
`)
	expect_refused_refactoring(t, EXTRACT, "several values", `
package game

run :: proc(values: map[int]int) {
	value, found := <sel|values[1]|>
}
`)
}

@(test)
extract_variable_refuses_places :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "assigned to", `
package game

Point :: struct { at: [2]int }

run :: proc(point: ^Point) {
	<sel|point.at|>[0] = 1
}
`)
	expect_refused_refactoring(t, EXTRACT, "address is taken", `
package game

Point :: struct { x: int }

set :: proc(value: ^int) {}

run :: proc(point: Point) {
	point := point
	set(&<sel|point.x|>)
}
`)
}

@(test)
extract_variable_refuses_names_of_the_statement_itself :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "'count' is declared by the statement itself", `
package game

run :: proc(items: []int) {
	if count := len(items); <sel|count * 2|> > 4 {}
}
`)
}

@(test)
extract_variable_is_not_offered_where_there_is_no_value :: proc(t: ^testing.T) {
	expect_no_code_action(t, EXTRACT, `
package game

run :: proc(value: int) {
	other := val<|>ue
}
`)
	expect_no_code_action(t, EXTRACT, `
package game

log :: proc() {}

run :: proc() {
	<sel|log()|>
}
`)
	expect_no_code_action(t, EXTRACT, `
package game

next :: proc() -> int { return 1 }

run :: proc(values: ^[dynamic]int) {
	<sel|append(values, next())|>
}
`)
	expect_no_code_action(t, EXTRACT, `
package game

Point :: struct { x: int }

run :: proc() {
	point: <sel|Point|>
}
`)
	expect_no_code_action(t, EXTRACT, `
package game

log :: proc() {}

run :: proc() {
	other := <sel|log|>
}
`)
}

@(test)
extract_variable_refuses_half_an_expression :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "only a part", `
package game

run :: proc(first, second: int) -> int {
	return fir<sel|st + sec|>ond
}
`)
}

@(test)
extract_variable_can_replace_every_occurrence :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract variable, replace 3 occurrences", `
 package game
 
 Size :: struct { width, height: int }
 
 log :: proc(value: int) {}
 
 run :: proc(size: Size) {
-	log(size.width * size.height)
+	product := size.width * size.height
+	log(product)
 	if size.width > 0 {
-		log(<sel|size.width * size.height|>)
+		log(product)
 	}
-	total := size.width * size.height
+	total := product
 }
`)
}

@(test)
extract_variable_replaces_occurrences_only_until_the_value_changes :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract variable, replace 2 occurrences", `
 package game
 
 run :: proc(a, b: int) {
 	a := a
-	x := <sel|a * b|>
-	y := a * b
+	product := a * b
+	x := product
+	y := product
 	a = 2
 	z := a * b
 }
`)
}

@(test)
extract_variable_does_not_merge_calls :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Extract variable, replace all occurrences", "would be called once instead of 2 times", `
package game

next :: proc() -> int { return 1 }

run :: proc() {
	a := <sel|next()|>
	b := next()
}
`)
}

@(test)
extract_variable_takes_a_free_name :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 sum2 :: proc() {}
 
 run :: proc(a, b: int) {
 	sum := 0
-	sum = <sel|a + b|>
+	sum3 := a + b
+	sum = sum3
 }
`)
}

@(test)
extract_constant_at_file_level_and_where_one_is_needed :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game
 
+PRODUCT :: 16 * 1024
+
 // How much may be read at once.
-LIMIT :: <sel|16 * 1024|> + 1
+LIMIT :: PRODUCT + 1
`)
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game
 
 run :: proc() {
-	buffer: [<sel|4 * 4|>]u8
+	PRODUCT :: 4 * 4
+	buffer: [PRODUCT]u8
 }
`)
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game
 
 run :: proc(a: int) {
+	SUM :: 1 + 2
 	switch a {
-	case <sel|1 + 2|>:
+	case SUM:
 	}
 }
`)
}

@(test)
extract_variable_keeps_line_ends_and_places_after_wide_characters :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, "\n package game\r\n \r\n run :: proc(a, b: int) {\r\n-\t/* größe 𝄞 */ x := <sel|a * b|> + 1\r\n+\tproduct := a * b\r\n+\t/* größe 𝄞 */ x := product + 1\r\n }\r\n")
}

@(test)
extract_variable_works_in_a_file_of_another_target :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 #+build windows
 package game
 
 run :: proc(a, b: int) -> int {
-	return <sel|a * b|> + 1
+	product := a * b
+	return product + 1
 }
`)
}

@(test)
extract_constant_from_the_value_of_a_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game
 
 run :: proc() {
+	VALUE :: 4
-	LIMIT :: <sel|4|> * 2
+	LIMIT :: VALUE * 2
 }
`)
}

@(test)
extract_variable_is_not_offered_for_the_type_of_an_assertion :: proc(t: ^testing.T) {
	expect_no_code_action(t, EXTRACT, `
package game

run :: proc(value: Maybe(int)) -> int {
	return value.<sel|?|> or_else 1
}
`)
}

@(test)
extract_variable_takes_the_type_from_the_use_and_not_from_around_it :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(text: string) -> bool {
-	return len(text) > 1 && text[<sel|1|>] == 'x'
+	value := 1
+	return len(text) > 1 && text[value] == 'x'
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a, limit: rune) -> bool {
-	return limit > 0 && a <= <sel|0xffff|>
+	value: rune = 0xffff
+	return limit > 0 && a <= value
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 Value :: union { u8, string }
 
 use :: proc(value: Value) {}
 
 run :: proc() {
-	use(<sel|3|>)
+	value: Value = 3
+	use(value)
 }
`)
}

@(test)
extract_variable_goes_before_the_tags_and_labels_of_a_statement :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 Color :: enum { Red, Green }
 
 pick :: proc() -> Color { return .Red }
 
 run :: proc() {
-	#partial switch <sel|pick()|> {
+	color := pick()
+	#partial switch color {
 	case .Red:
 	}
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a, b: int) {
-	outer: for i in <sel|a + b|> ..< 3 {
+	sum := a + b
+	outer: for i in sum ..< 3 {
 		if i == 1 { break outer }
 	}
 }
`)
}

@(test)
extract_variable_is_not_offered_where_only_a_literal_is_allowed :: proc(t: ^testing.T) {
	expect_no_code_action(t, EXTRACT_CONSTANT, `
package game

@(private = <sel|"file"|>)
limit := 3
`)
	expect_no_code_action(t, EXTRACT_CONSTANT, `
package game

size := #config(<sel|SIZE|>, 3)
`)
}

@(test)
extract_variable_keeps_a_shift_amount_unsigned :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(bits: u64) -> u64 {
-	return bits >> <sel|4|>
+	value: uint = 4
+	return bits >> value
 }
`)
}

@(test)
extract_variable_from_an_init_statement_and_through_using :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 Player :: struct { health: int }
 
 run :: proc(using player: ^Player) {
+	sum := health + 1
-	if count := <sel|health + 1|>; count > 2 {}
+	if count := sum; count > 2 {}
 }
`)
}

@(test)
extract_constant_from_a_default_value_and_a_when_condition :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game
 
+VALUE :: 3
+
-run :: proc(count := <sel|3|>) {}
+run :: proc(count := VALUE) {}
`)
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game
 
 SIZE :: 4
 
+CONDITION :: SIZE > 2
+
-when <sel|SIZE > 2|> {
+when CONDITION {
 }
`)
}

@(test)
extract_variable_works_with_generics_groups_and_named_arguments :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 largest :: proc(values: []$T, limit: T) -> T {
-	return max(limit, <sel|values[0]|>)
+	value := values[0]
+	return max(limit, value)
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game
 
 double_int :: proc(value: int) -> int { return value * 2 }
 double_f32 :: proc(value: f32) -> f32 { return value * 2 }
 double :: proc{double_int, double_f32}
 
 run :: proc(a: f32) {
-	log(value = <sel|double(a)|>)
+	double2 := double(a)
+	log(value = double2)
 }
 
 log :: proc(value: f32) {}
`)
}

@(test)
extract_variable_ignores_syntax_errors_elsewhere :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a: int) -> int {
-	return <sel|a * 2|> + 1
+	product := a * 2
+	return product + 1
 }
 
 broken :: proc() {
 	x :=
 }
`)
}

@(test)
extract_variable_keeps_line_ends_and_counts_columns_in_utf16 :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, "\n package game\r\n \r\n run :: proc(a: int) {\r\n+\tproduct := a * 2\r\n-\tlog(\"h\u00e9llo \U0001F600\", <sel|a * 2|>)\r\n+\tlog(\"h\u00e9llo \U0001F600\", product)\r\n }\r\n \r\n log :: proc(text: string, value: int) {}\r\n")
}

@(test)
extract_variable_edits_at_once_for_an_editor_that_cannot_resolve :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.eager_code_actions = true
	files, _ := testkit.parse_project("package game\n\nrun :: proc(a: int) -> int {\n\treturn a * 2\n}\n")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_refactoring(client, EXTRACT, `
 package game
 
 run :: proc(a: int) -> int {
-	return <sel|a * 2|>
+	product := a * 2
+	return product
 }
`)
}

@(test)
extract_variable_counts_occurrences_for_an_editor_that_cannot_resolve :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.eager_code_actions = true
	files, _ := testkit.parse_project("package game\n\nrun :: proc(a: int) -> int {\n\tx := a * 2\n\treturn x + a * 2\n}\n")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_refactoring(client, "Extract variable, replace 2 occurrences", `
 package game

 run :: proc(a: int) -> int {
-	x := <sel|a * 2|>
-	return x + a * 2
+	product := a * 2
+	x := product
+	return x + product
 }
`)
}

@(test)
extract_variable_works_for_files_of_other_targets :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
=== game/start_windows.odin
 package game
 
 run :: proc(a: int) -> int {
-	return <sel|a * 2|>
+	product := a * 2
+	return product
 }
`)
	expect_refactoring(t, EXTRACT, `
 #+build windows
 package game
 
 run :: proc(a: int) -> int {
-	return <sel|a * 2|>
+	product := a * 2
+	return product
 }
`)
}

@(test)
extract_variable_refuses_all_occurrences_without_a_common_place :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT + ", replace all occurrences", "'b' is not declared where all of them are", `
package game

run :: proc() {
	if b := 3; b * 2 > 0 {
		log(<sel|b * 2|>)
	}
}

log :: proc(value: int) {}
`)
}

@(test)
extract_is_refused_for_what_only_the_procedure_knows :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_CONSTANT, "'T' is declared by the statement itself", `
package game

largest :: proc(value: $T) -> T where <sel|T == f64|> || T == f32 {
	return value
}
`)
	expect_refused_refactoring(t, EXTRACT, "only a constant can be declared outside of a procedure", `
package game

largest :: proc(value: $T) -> T where <sel|size_of(T) > 1|> {
	return value
}
`)
}

@(test)
extract_constant_goes_before_an_unrolled_loop :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game
 
 run :: proc(values: ^[4]int) {
+	VALUE :: 0
-	#unroll for i in <sel|0|> ..< 4 {
+	#unroll for i in VALUE ..< 4 {
 		values[i] = i
 	}
 }
`)
}

@(test)
extract_variable_leaves_calls_that_run_something_later :: proc(t: ^testing.T) {
	for callee in ([]string{"lock", "alias", "either"}) {
		expect_refused_refactoring(t, EXTRACT, "at the end of the block", strings.concatenate({`
package game

@(deferred_none = unlock)
lock :: proc() -> bool { return true }
other :: proc(count: int) -> bool { return true }
unlock :: proc() {}
alias :: lock
either :: proc{lock, other}

run :: proc() {
	if <sel|`, callee, `()|> {
		log()
	}
}

log :: proc() {}
`}, context.temp_allocator))
	}
}

@(test)
extract_variable_takes_nothing_as_safe_in_files_of_other_targets :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "", `
=== game/start_windows.odin
package game

count := 0

run :: proc() {
	log(reset(), <sel|count + 1|>)
}

reset :: proc() -> int { count = 0; return 0 }
log :: proc(a, b: int) {}
`)
}

@(test)
extract_variable_is_refused_when_a_name_is_unknown :: proc(t: ^testing.T) {
	other_os := ".Linux" if ODIN_OS == .Windows else ".Windows"
	other_name := "linux" if ODIN_OS == .Windows else "windows"
	run, _ := strings.replace_all(`
=== game/run.odin
package game

run :: proc() {
	when ODIN_OS == OTHER_OS {
		if <sel|negate(lock())|> {}
	}
}

negate :: proc(value: bool) -> bool { return !value }
`, "OTHER_OS", other_os, context.temp_allocator)
	lock, _ := strings.replace_all(`=== game/lock_OTHER_NAME.odin
package game

@(deferred_none = unlock)
lock :: proc() -> bool { return true }
unlock :: proc() {}
`, "OTHER_NAME", other_name, context.temp_allocator)
	expect_refused_refactoring(t, EXTRACT, "'lock' runs something at the end of the block around it", strings.concatenate({run, lock}, context.temp_allocator))
	expect_refused_refactoring(t, EXTRACT, "'lock' is unknown here", run)
}

@(test)
extract_variable_indents_in_a_block_of_one_line :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 f :: proc(a: int) {}

 run :: proc() {
-	{x := 2; f(<sel|x + 2|>)}
+	{x := 2
+		sum := x + 2
+		f(sum)
+	}
 }
`)
}
