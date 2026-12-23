package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:encoding/json"
import "core:testing"

@(test)
a_selection_grows_from_a_name_to_the_file :: proc(t: ^testing.T) {
	expect_selections(t, `
package game

// Heals a player.
@(private)
heal :: proc(player: ^Player, amount: int) {
	log("heal")
	if amount > 0 {
		apply(player.sta<|>ts.health, amount * 2)
	}
}
`, {
		"stats",
		"player.stats",
		"player.stats.health",
		"player.stats.health, amount * 2",
		"apply(player.stats.health, amount * 2)",
		"{\n\t\tapply(player.stats.health, amount * 2)\n\t}",
		"if amount > 0 {\n\t\tapply(player.stats.health, amount * 2)\n\t}",
		"log(\"heal\")\n\tif amount > 0 {\n\t\tapply(player.stats.health, amount * 2)\n\t}",
		"{\n\tlog(\"heal\")\n\tif amount > 0 {\n\t\tapply(player.stats.health, amount * 2)\n\t}\n}",
		"proc(player: ^Player, amount: int) {\n\tlog(\"heal\")\n\tif amount > 0 {\n\t\tapply(player.stats.health, amount * 2)\n\t}\n}",
		"heal :: proc(player: ^Player, amount: int) {\n\tlog(\"heal\")\n\tif amount > 0 {\n\t\tapply(player.stats.health, amount * 2)\n\t}\n}",
		"@(private)\nheal :: proc(player: ^Player, amount: int) {\n\tlog(\"heal\")\n\tif amount > 0 {\n\t\tapply(player.stats.health, amount * 2)\n\t}\n}",
		"// Heals a player.\n@(private)\nheal :: proc(player: ^Player, amount: int) {\n\tlog(\"heal\")\n\tif amount > 0 {\n\t\tapply(player.stats.health, amount * 2)\n\t}\n}",
	})
}

@(test)
a_selection_grows_through_parameters_and_fields :: proc(t: ^testing.T) {
	expect_selections(t, "package game\n\nmove :: proc(x, y: in<|>t, speed: f32) ---\n", {
		"int",
		"x, y: int",
		"x, y: int, speed: f32",
		"proc(x, y: int, speed: f32)",
		"proc(x, y: int, speed: f32) ---",
		"move :: proc(x, y: int, speed: f32) ---",
	})
	expect_selections(t, "package game\n\nPlayer :: struct {\n\t// Points\n\thea<|>lth: int, // left\n\tname: string,\n}\n", {
		"health",
		"health: int",
		"// Points\n\thealth: int",
		"// Points\n\thealth: int, // left\n\tname: string",
		"struct {\n\t// Points\n\thealth: int, // left\n\tname: string,\n}",
		"Player :: struct {\n\t// Points\n\thealth: int, // left\n\tname: string,\n}",
	})
}

@(test)
a_selection_grows_through_the_variants_of_a_union :: proc(t: ^testing.T) {
	expect_selections(t, "package game\n\nShape :: union {Cir<|>cle, Square}\n", {
		"Circle",
		"Circle, Square",
		"union {Circle, Square}",
		"Shape :: union {Circle, Square}",
	})
}

@(test)
a_selection_grows_through_literals_and_cases :: proc(t: ^testing.T) {
	expect_selections(t, "package game\n\nnames := []string{\"first na<|>me\", \"b\"}\n", {
		"name",
		"first name",
		"\"first name\"",
		"\"first name\", \"b\"",
		"[]string{\"first name\", \"b\"}",
		"names := []string{\"first name\", \"b\"}",
	})
	expect_selections(t, "package game\n\nmain :: proc() {\n\tswitch key {\n\tcase .Left:\n\t\ta()\n\t\tb<|>()\n\tcase:\n\t}\n}\n", {
		"b",
		"b()",
		"a()\n\t\tb()",
		"case .Left:\n\t\ta()\n\t\tb()",
		"case .Left:\n\t\ta()\n\t\tb()\n\tcase:",
		"{\n\tcase .Left:\n\t\ta()\n\t\tb()\n\tcase:\n\t}",
		"switch key {\n\tcase .Left:\n\t\ta()\n\t\tb()\n\tcase:\n\t}",
		"{\n\tswitch key {\n\tcase .Left:\n\t\ta()\n\t\tb()\n\tcase:\n\t}\n}",
		"proc() {\n\tswitch key {\n\tcase .Left:\n\t\ta()\n\t\tb()\n\tcase:\n\t}\n}",
		"main :: proc() {\n\tswitch key {\n\tcase .Left:\n\t\ta()\n\t\tb()\n\tcase:\n\t}\n}",
	})
}

@(test)
a_selection_grows_through_comments :: proc(t: ^testing.T) {
	expect_selections(t, "package game\n\n// Heals a pla<|>yer\n// at once\nheal :: proc() {}\n", {
		"player",
		"// Heals a player",
		"// Heals a player\n// at once",
		"// Heals a player\n// at once\nheal :: proc() {}",
	})
	expect_selections(t, "package game\n\nmain :: proc() {\n\ta()\n\t/* no<|>w */\n\tb()\n}\n", {
		"now",
		"/* now */",
		"a()\n\t/* now */\n\tb()",
		"{\n\ta()\n\t/* now */\n\tb()\n}",
		"proc() {\n\ta()\n\t/* now */\n\tb()\n}",
		"main :: proc() {\n\ta()\n\t/* now */\n\tb()\n}",
	})
}

@(test)
a_selection_grows_from_imports_and_empty_places :: proc(t: ^testing.T) {
	expect_selections(t, "package ga<|>me\n", {"game", "package game"})
	expect_selections(t, "package game\n\nimport \"core:str<|>ings\"\n", {"strings", "core:strings", "\"core:strings\"", "import \"core:strings\""})
	expect_selections(t, "package game\n<|>\nx := 1\n", {})
	expect_selections(t, "<|>", {})
}

@(test)
every_cursor_gets_its_own_selection :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n\nx := 1\ny := 2\n")
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	params := lsp.Selection_Range_Params{{testkit.uri_in(client, "main.odin")}, {{2, 0}, {3, 0}, {900, 5}}}
	selections, _ := testkit.request_result(client, "textDocument/selectionRange", params, []json.Value)
	if testing.expect_value(t, len(selections), 3) {
		testing.expect_value(t, testkit.selection_steps(selections[0])[0], lsp.Range{{2, 0}, {2, 1}})
		testing.expect_value(t, testkit.selection_steps(selections[1])[0], lsp.Range{{3, 0}, {3, 1}})
		testing.expect_value(t, testkit.selection_steps(selections[2])[0], lsp.Range{{0, 0}, {4, 0}})
	}
}
