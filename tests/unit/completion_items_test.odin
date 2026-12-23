package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"

@(private = "file")
TYPES :: `
package game

import "core:strings"

// Everything that walks.
Entity :: struct {
	// How much it can take.
	health: int,
	name: string, // shown above its head
}
Direction :: enum { North, South = 7 }

// Restores health.
//
// Never more than <LIMIT>.
heal :: proc(entity: ^Entity, amount: int, force := false, loc := #caller_location) -> bool { return true }
@(deprecated = "use heal")
cure :: proc() {}
rest :: proc(minutes := 5) {}
say :: proc(parts: ..string) {}
LIMIT :: 100
speed: f32
restore :: proc{heal, cure}

main :: proc(entity: ^Entity) {
	`

@(private = "file")
with_types :: proc(code: string) -> string {
	return testkit.join_source(TYPES, code, "\n}\n")
}

@(test)
items_tell_kind_type_and_documentation :: proc(t: ^testing.T) {
	expect_completion_item(t, with_types("<|>"), "entity", {kind = .Variable, detail = "^Entity"})
	expect_completion_item(t, with_types("<|>"), "speed", {kind = .Variable, detail = "f32"})
	expect_completion_item(t, with_types("<|>"), "LIMIT", {kind = .Constant, detail = "100"})
	expect_completion_item(t, with_types("<|>"), "Entity", {kind = .Struct, detail = "struct", documentation = "Everything that walks."})
	expect_completion_item(t, with_types("<|>"), "Direction", {kind = .Enum, detail = "enum"})
	expect_completion_item(t, with_types("<|>"), "strings", {
		kind          = .Module,
		detail        = "core:strings",
		documentation = "A `string` builder, as well as procedures to manipulate `UTF-8` encoded strings.",
	})
	expect_completion_item(t, with_types("<|>"), "heal", {
		kind          = .Function,
		detail        = "proc(entity: ^Entity, amount: int, force := false, loc := #caller_location) -> bool",
		documentation = "Restores health.\n\nNever more than <LIMIT>.",
	})
	expect_completion_item(t, with_types("<|>"), "restore", {kind = .Function, detail = "proc{heal, cure}"})
	expect_completion_item(t, with_types("entity.<|>"), "health", {kind = .Field, detail = "int", documentation = "How much it can take."})
	expect_completion_item(t, with_types("entity.<|>"), "name", {kind = .Field, detail = "string", documentation = "shown above its head"})
	expect_completion_item(t, with_types("x: Direction = .<|>"), "South", {kind = .Enum_Member, detail = "7"})
	expect_completion_item(t, with_types("<|>"), "int", {kind = .Class})
}

@(test)
items_tell_more_to_clients_that_understand_it :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {label_details = true, commit_characters = true, documentation_format = {lsp.MARKDOWN}})
	defer testkit.stop_server(editor)
	expect_completion_item(editor, with_types("<|>"), "heal", {
		kind              = .Function,
		detail            = "proc(entity: ^Entity, amount: int, force := false, loc := #caller_location) -> bool",
		label_detail      = "(entity: ^Entity, amount: int, force := false, loc := #caller_location) -> bool",
		documentation     = "Restores health.\n\nNever more than \\<LIMIT>.",
		commit_characters = "(",
	})
	expect_completion_item(editor, with_types("<|>"), "entity", {kind = .Variable, detail = "^Entity", commit_characters = "."})
}

@(test)
deprecated_items_are_marked_and_come_last :: proc(t: ^testing.T) {
	source := "package game\n\n@(deprecated = \"use heal\")\nheal_all :: proc() {}\nheal_one :: proc() {}\n\nmain :: proc() {\n\theal<|>\n}\n"
	for support in ([]lsp.Completion_Item_Support{{deprecated = true}, {tags = {value_set = {.Deprecated}}}}) {
		editor := testkit.start_editor(t, support)
		defer testkit.stop_server(editor)
		expect_completion_item(editor, source, "heal_all", {kind = .Function, detail = "proc()", is_deprecated = true})
		expect_first_completions(editor, source, {"heal_one", "heal_all"})
	}
	expect_completion_item(t, source, "heal_all", {kind = .Function, detail = "proc()"})
}

@(private = "file")
expect_inserted :: proc(t: ^testing.T, accept, before, after: string, loc := #caller_location) {
	editor := testkit.start_editor(t, {snippets = true}, loc)
	defer testkit.stop_server(editor, loc)
	diff := testkit.join_source(with_context(), "-\t", before, "\n+\t", after, "\n }\n")
	expect_completion_edit(editor, accept, diff, loc)
}

@(private = "file")
with_context :: proc() -> string {
	return `
 package game
 
 Entity :: struct { health: int, on_heal: proc() }
 heal :: proc(entity: ^Entity, amount: int, force := false) {}
 rest :: proc(minutes := 5) {}
 say :: proc(parts: ..string) {}
 stop :: proc() {}
 make_one :: proc($T: typeid, count: int) {}
 either :: proc{heal, stop}
 
 main :: proc(entity: ^Entity) {
`
}

@(test)
procedures_are_inserted_as_calls_if_snippets_are_known :: proc(t: ^testing.T) {
	expect_inserted(t, "heal", "he<|>", "heal(${1:entity}, ${2:amount})$0")
	expect_inserted(t, "stop", "x := st<|>", "x := stop()")
	expect_inserted(t, "rest", "re<|>", "rest($1)$0")
	expect_inserted(t, "say", "sa<|>", "say($1)$0")
	expect_inserted(t, "either", "ei<|>", "either($1)$0")
	expect_inserted(t, "make_one", "ma<|>", "make_one(${1:T}, ${2:count})$0")
	expect_inserted(t, "len", "x := le<|>", "x := len($1)$0")
	expect_inserted(t, "amount =", "heal(am<|>)", "heal(amount = )")
}

@(test)
procedures_are_inserted_by_name_where_a_call_makes_no_sense :: proc(t: ^testing.T) {
	expect_inserted(t, "stop", "s<|>()", "stop()")
	expect_inserted(t, "stop", "entity.on_heal = st<|>", "entity.on_heal = stop")
	expect_inserted(t, "stop", "alias :: st<|>", "alias :: stop")
	expect_inserted(t, "stop", "both :: proc{heal, st<|>}", "both :: proc{heal, stop}")
	expect_inserted(t, "entity", "en<|>", "entity")
}

@(test)
the_whole_word_around_the_cursor_is_replaced :: proc(t: ^testing.T) {
	expect_inserted(t, "entity", "x := en<|>xyz", "x := entity")
	expect_inserted(t, "health", "x := entity.he<|>xyz + 1", "x := entity.health + 1")
	expect_inserted(t, "health", "x := entity.<|>name", "x := entity.health")
	expect_inserted(t, "entity", "x := <|>name", "x := entityname")
}

@(test)
documentation_survives_what_is_typed_after_the_list :: proc(t: ^testing.T) {
	start :: "package game\n\n// Of another name\nhealer :: proc() { heal: int; _ = heal }\n\n"
	before :: "main :: proc() {\n\the<|>\n}\n\n"
	after :: "// Makes it whole\nheal :: proc() {}\n"
	expected :: testkit.Expected_Completion{kind = .Function, detail = "proc()", documentation = "Makes it whole"}
	source := testkit.join_source(start, before, after)
	expect_completion_item(t, source, "heal", expected)
	for typed in ([]string{"heal", "h", "heal()\n\theal", "healer(); healer(); healer(); heal"}) {
		expect_completion_item(t, source, "heal", expected, edited = testkit.join_source(start, "main :: proc() {\n\t", typed, "\n}\n\n", after))
	}
	expect_completion_item(t, source, "heal", expected, edited = testkit.join_source(start, "main :: proc() {\n\the\n}\n\nhealers :: proc() {}\n\n", after))
	expect_completion_item(t, source, "heal", {kind = .Function, detail = "proc()"}, edited = "package game\n")
	expect_completion_item(t, source, "heal", {kind = .Function, detail = "proc()"}, edited = "package game\n\nmain :: proc() {\n\theal()\n}\n")
}
