package e2e_tests

import "../testkit"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
wait_until_offered :: proc(client: ^testkit.Client, source, label: string, loc := #caller_location) {
	started := time.tick_now()
	for time.tick_since(started) < testkit.INDEX_TIMEOUT {
		if testkit.is_completion_offered(client, source, label, loc) {
			return
		}
		time.sleep(5 * time.Millisecond)
	}
	testing.expectf(client.t, false, "%q was never offered", label, loc = loc)
}

@(test)
the_binary_completes_members_while_they_are_typed :: proc(t: ^testing.T) {
	client := start_server(t, "\npackage game\n")
	defer stop_server(client)
	expect_completions_while_typing(client, `
=== player.odin
package game

Weapon :: struct { damage: int }
Player :: struct { health: int, weapon: ^Weapon }

hurt :: proc(player: ^Player, by: ^Weapon) {
	<sel|if player.health > by.damage {
		player.weapon.damage += 1
	}|>
}
`)
}

@(test)
the_binary_adds_the_import_of_a_completed_name :: proc(t: ^testing.T) {
	config := strings.concatenate({"\n=== other.odin\npackage game\n=== ravenls.json\n", testkit.odin_root_config(testkit.fixture_root(context.temp_allocator)), "\n"}, context.temp_allocator)
	client := start_server(t, config)
	defer stop_server(client)
	wait_until_offered(client, "\npackage game\n\nmain :: proc() {\n\tname := to_up<|>\n}\n", "strings.to_upper")
	expect_completion_edit(client, "strings.to_upper", `
=== main.odin
 package game
 
+import "core:strings"
+
 main :: proc() {
-	name := to_up<|>
+	name := strings.to_upper
 }
`)
}

@(test)
the_binary_offers_a_file_of_another_system_what_that_system_has :: proc(t: ^testing.T) {
	suffix := "windows" if ODIN_OS != .Windows else "linux"
	config := strings.concatenate({"\n=== other.odin\npackage game\n=== ravenls.json\n", testkit.odin_root_config(testkit.fixture_root(context.temp_allocator)), "\n=== lib/lib_", suffix, ".odin\npackage lib\n\nonly_there :: proc() {}\n"}, context.temp_allocator)
	client := start_server(t, config)
	defer stop_server(client)
	source := strings.concatenate({"\n=== app/main_", suffix, ".odin\npackage app\n\nrun :: proc() {\n\tonly_th<|>\n}\n"}, context.temp_allocator)
	wait_until_offered(client, source, "lib.only_there")
}

@(test)
the_binary_turns_a_value_and_a_dot_into_a_call :: proc(t: ^testing.T) {
	config := strings.concatenate({"\n=== other.odin\npackage game\n=== ravenls.json\n", testkit.odin_root_config(testkit.fixture_root(context.temp_allocator)), "\n"}, context.temp_allocator)
	client := start_server(t, config)
	defer stop_server(client)
	wait_until_offered(client, "\npackage game\n\nmain :: proc() {\n\tname := \"odin\"\n\tx := name.contai<|>\n}\n", "contains")
	expect_completion_edit(client, "contains", `
=== main.odin
 package game
 
+import "core:strings"
+
 main :: proc() {
 	name := "odin"
-	x := name.contai<|>
+	x := strings.contains(name, )
 }
`)
}

@(test)
the_binary_explains_a_completion :: proc(t: ^testing.T) {
	client := start_server(t, "\npackage game\n")
	defer stop_server(client)
	expect_completion_item(client, `
=== player.odin
package game

// Restores health.
heal :: proc(amount: int) {}

main :: proc() {
	he<|>
}
`, "heal", {kind = .Function, detail = "proc(amount: int)", documentation = "Restores health."})
}

@(test)
the_binary_offers_no_package_that_reaches_this_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := strings.concatenate({`
=== mid/mid.odin
package mid

import "../game"
=== far/far.odin
package far

import "../mid"

launch :: proc() {}
=== free/free.odin
package free

launch :: proc() {}
launch_later :: proc() {}
=== ravenls.json
`, testkit.odin_root_config(testkit.fixture_root()), "\n"})
	client := start_server(t, project)
	defer stop_server(client)
	source := "\n=== game/game.odin\npackage game\n\nlaunch_all :: proc() {\n\tlau<|>\n}\n"
	wait_until_offered(client, source, "free.launch")
	expect_completions(client, source, {"free.launch"}, {"far.launch"})
	testkit.expect_first_completions(client, source, {"launch_all", "free.launch", "free.launch_later"})
}

@(test)
the_binary_completes_declarations_assembly_directives_and_field_tags :: proc(t: ^testing.T) {
	cases := []struct {source: string, includes, excludes: []string}{
		{"\npackage game\n\nBase :: struct {}\n\n@(<|>)\nT :: Base\n", {"deprecated", "objc_class", "tag"}, {"thread_local", "export"}},
		{"\npackage game\n\n@(<|>)\nspeed: int", {"align", "rodata"}, {"deprecated", "test"}},
		{"\npackage game\n\nforeign {\n\t@(<|>)\n\tf :: proc() ---\n}\n", {"cold", "link_name"}, {"export", "no_instrumentation"}},
		{"\npackage game\n\nsum :: asm(a: u64) [ #<|> ] { mov a, a }\n", {"align_stack", "clobber", "preserve", "pure", "volatile"}, {"load", "partial"}},
		{"\npackage game\n\nEntity :: struct {\n\tname: string `<|>`\n}\n", {"json", "fmt", "cbor"}, {"parse", "health"}},
	}
	for c in cases {
		client := start_server(t, c.source)
		expect_completions(client, c.source, c.includes, c.excludes)
		stop_server(client)
	}
}

@(test)
the_binary_escapes_the_value_of_a_double_quoted_field_tag :: proc(t: ^testing.T) {
	source := "\npackage game\n\nEntity :: struct {\n\tname: string \"js<|>\"\n}\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_no_completions(client, source, typed = "\"")
	expect_completion_edit(client, "json", `
 package game

 Entity :: struct {
-	name: string "js<|>"
+	name: string "json:\"\""
 }
`)
}

@(test)
the_binary_completes_a_field_tag_key_that_has_a_value :: proc(t: ^testing.T) {
	source := "\npackage game\n\nEntity :: struct {\n\tname: string `js<|>:\"name\"`\n}\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_completion_edit(client, "json", "\n package game\n\n Entity :: struct {\n-\tname: string `js<|>:\"name\"`\n+\tname: string `json:\"name\"`\n }\n")
}

@(test)
the_binary_offers_omitempty_only_after_the_name_of_a_json_key :: proc(t: ^testing.T) {
	cases := []struct {source: string, is_offered: bool}{
		{"\npackage game\n\nEntity :: struct {\n\tname: string `json:\"<|>\"`\n}\n", false},
		{"\npackage game\n\nEntity :: struct {\n\tname: string `json:\"name,<|>\"`\n}\n", true},
	}
	for c in cases {
		client := start_server(t, c.source)
		if c.is_offered {
			expect_completions(client, c.source, {"omitempty"})
		} else {
			expect_no_completions(client, c.source)
		}
		stop_server(client)
	}
}

@(test)
the_binary_survives_completion_past_text_that_is_no_tag :: proc(t: ^testing.T) {
	source := "\npackage game\n\nEntity :: struct {\n\tname: string `json:x fm<|>\n\nmain :: proc() {\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_no_completions(client, source)
	expect_no_completions(client, source)
}

@(test)
the_binary_survives_completion_beside_a_variant_without_a_type :: proc(t: ^testing.T) {
	source := "\npackage game\n\nShape :: union { Nope, ^Nope, int }\n\nmain :: proc() {\n\tshape: Shape\n\tswitch value in shape {\n\tcase <|>\n\t}\n}\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_completions(client, source, {"int"}, {"^unknown"})
}

@(test)
the_binary_survives_completion_in_half_typed_file_tags :: proc(t: ^testing.T) {
	for source in ([]string{"#+ <|>\npackage game\n", "#<|>+build linux\npackage game\n"}) {
		client := start_server(t, source)
		if strings.has_prefix(source, "#+") {
			expect_completions(client, source, {"build"})
		} else {
			expect_no_completions(client, source)
		}
		stop_server(client)
	}
}

@(test)
the_binary_offers_typed_constants_no_attribute_of_types :: proc(t: ^testing.T) {
	source := "\npackage game\n\nColor :: struct { r: u8 }\n\n@(<|>)\nRED :: Color{1}\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_completions(client, source, {"private", "tag"}, {"deprecated", "objc_class", "raddbg_type_view"})
}

@(test)
the_binary_offers_procedure_attributes_above_an_unfinished_signature :: proc(t: ^testing.T) {
	source := "\npackage game\n\n@(<|>)\nheal :: proc() -> int\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_completions(client, source, {"require_results", "cold"}, {"objc_class"})
}

@(test)
the_binary_offers_diverging_procedures_no_require_results :: proc(t: ^testing.T) {
	source := "\npackage game\n\n@(<|>)\ndie :: proc() -> ! { for {} }\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_completions(client, source, {"disabled"}, {"require_results"})
}
