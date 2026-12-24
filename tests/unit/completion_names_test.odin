package unit_tests

import "../testkit"
import "core:testing"

@(test)
completion_offers_what_is_visible_at_the_cursor :: proc(t: ^testing.T) {
	expect_completions(t, `
=== main.odin
package game

import "core:strings"

Entity :: struct { health: int }
speed := 1

move :: proc(entity: ^Entity, amount: int) {
	early := 1
	{
		hidden := 2
	}
	<|>
	late := 3
}
=== other.odin
package game

helper :: proc() {}
@(private = "file")
secret :: 1
`, includes = {"strings", "Entity", "speed", "move", "entity", "amount", "early", "helper", "len", "int"}, excludes = {"hidden", "late", "secret", "health"})
}

@(test)
completion_filters_by_the_word_before_the_cursor :: proc(t: ^testing.T) {
	expect_completions(t, `
package game

health := 1
speed := 1

main :: proc() {
	he<|>
}
`, includes = {"health"}, excludes = {"speed", "main"})
	expect_completions(t, `
package game

max_player_health := 1

main :: proc() {
	x := mph<|>
}
`, includes = {"max_player_health"}, excludes = {"main"})
}

@(test)
completion_offers_no_variable_inside_its_own_value :: proc(t: ^testing.T) {
	for start in ([]string{"count := ", "count := co", "count: int = ", "count := next(", "if count := ", "other, count := ", "count := []int{"}) {
		expect_completions(t, testkit.join_source("package game\n\ncounter := 1\n\nmain :: proc() {\n\t", start, "<|>\n}\n"), {"counter"}, {"count"})
	}
	expect_completions(t, `
package game

main :: proc() {
	if count := 1; <|>
}
`, includes = {"count"})
	expect_completions(t, `
package game

Node :: struct { next: ^<|> }
`, includes = {"Node"})
}

@(test)
completion_keeps_variables_of_an_outer_procedure_out :: proc(t: ^testing.T) {
	expect_completions(t, `
package game

main :: proc() {
	outer := 1
	LIMIT :: 2
	@(static) kept := 3
	run := proc() {
		<|>
	}
}
`, includes = {"LIMIT", "kept", "main"}, excludes = {"outer", "run"})
}

@(test)
nothing_is_offered_in_comments_texts_and_numbers :: proc(t: ^testing.T) {
	for code in ([]string{
		"// he<|>",
		"/* he<|> */",
		"/* he\n\the<|>",
		"x := \"he<|>",
		"x := \"he<|>\"",
		"x := `he\n<|>`",
		"x := 'h<|>'",
		"x := 12<|>",
		"x := 1.5<|>",
		"x := 1.<|>",
		"x := 0x<|>",
		"// he<|>\n\tx := 1",
	}) {
		expect_no_completions(t, testkit.join_source("package game\n\nhealth := 1\n\nmain :: proc() {\n\t", code, "\n}\n"))
	}
}

@(test)
nothing_is_offered_where_a_new_name_is_written :: proc(t: ^testing.T) {
	for code in ([]string{
		"package he<|>",
		"package game\n\nimport he<|>",
		"package game\n\nmain :: proc(he<|>",
		"package game\n\nmain :: proc(a: int, he<|>)",
		"package game\n\nT :: struct { he<|> }",
		"package game\n\nT :: struct {\n\ta: int,\n\the<|>\n}",
		"package game\n\nT :: enum { he<|> }",
		"package game\n\nT :: enum { A = 1, he<|> }",
		"package game\n\nT :: bit_field u8 { he<|> }",
		"package game\n\nf :: proc(a: $he<|>) {}",
	}) {
		expect_no_completions(t, testkit.join_source(code, "\n\nhealth :: int\n"))
	}
}

@(test)
only_types_and_packages_are_offered_as_a_type :: proc(t: ^testing.T) {
	for code in ([]string{
		"x: <|>",
		"x: ^<|>",
		"x: []<|>",
		"x: [4]<|>",
		"x: [dynamic]<|>",
		"x: map[<|>",
		"x: map[string]<|>",
		"x: proc(a: <|>",
		"x: proc() -> <|>",
		"x: proc() -> (<|>",
		"x: proc() -> (a: int, b: <|>",
		"x := cast(<|>",
		"x := transmute(^<|>",
		"x := []<|>",
		"x: struct { a: <|>",
		"x: union { int, <|>",
		"x: bit_set[<|>",
		"x: distinct <|>",
		"x: Maybe(int); y: <|>",
	}) {
		expect_completions(t, testkit.join_source("package game\n\nimport \"core:strings\"\n\nEntity :: struct {}\nspeed := 1\nLIMIT :: 5\n\nmain :: proc() {\n\t", code, "\n}\n"), {"Entity", "int", "strings"}, {"speed", "main", "len", "nil", "LIMIT"})
	}
}

@(test)
parameters_without_a_name_are_types :: proc(t: ^testing.T) {
	declarations := "package game\n\nEntity :: struct {}\nspeed := 1\n"
	expect_completions(t, testkit.join_source(declarations, "Player :: struct { on_hit: proc(<|>) }\n"), {"Entity", "int"}, {"speed"})
	expect_completions(t, testkit.join_source(declarations, "find :: proc(entities: []Entity, fits: proc(int, En<|>) -> bool) {}\n"), {"Entity"}, {"speed"})
	expect_completions(t, testkit.join_source(declarations, "find :: proc(<|>) {}\n"), {"using"}, {"Entity", "speed"})
	expect_completions(t, testkit.join_source(declarations, "Player :: struct { on_hit: proc(amount: int, <|>) }\n"), {"using"}, {"Entity", "speed"})
}

@(test)
a_name_is_not_offered_in_its_own_declaration :: proc(t: ^testing.T) {
	for code in ([]string{"value := val<|>", "val<|> := 1", "value, other := val<|>", "val<|> :: 1", "value :: val<|>", "for value in val<|>", "if value := val<|>", "val<|>: int"}) {
		expect_completions(t, testkit.join_source("package game\n\nmain :: proc() {\n\t", code, "\n}\n"), {"expand_values"}, {"value", "val"})
	}
	for code in ([]string{"value := val<|>", "value :: val<|>", "value: int = val<|>"}) {
		expect_completions(t, testkit.join_source("package game\n\n", code, "\n"), {"expand_values"}, {"value"})
	}
	expect_completions(t, "package game\n\nvalue :: proc() {\n\tval<|>\n}\n", {"value"})
	expect_completions(t, "package game\n\nmain :: proc() {\n\tvalue :: struct { next: ^val<|> }\n}\n", {"value"})
}

@(test)
parameters_of_a_type_are_offered_in_its_condition :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nGrid :: struct($Width: int, $T: typeid) where Wi<|> > 1 { cells: [Width]T }\n", {"Width"})
	expect_completions(t, "package game\n\nGrid :: struct($Width: int, $T: typeid) where Wi<|>\n", {"Width"})
	expect_completions(t, "package game\n\nfill :: proc(cells: [$Width]int) where Wi<|> > 1 {}\n", {"Width"})
}
