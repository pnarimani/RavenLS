package integration_tests

import "../testkit"
import "core:testing"

@(private = "file")
start_with_config :: proc(t: ^testing.T, config: string) -> ^testkit.Client {
	options := testkit.default_options()
	options.position_encodings = {"utf-16"}
	files := []testkit.Project_File{{"notes.odin", {text = "package game\n"}}, {"ravenls.json5", {text = config}}}
	return testkit.start_in_process_server(t, files, options)
}

@(test)
formatting_counts_in_the_units_of_the_editor :: proc(t: ^testing.T) {
	client := start_with_config(t, "{}")
	defer testkit.disconnect(client)
	expect_formatting(client, `
 package game

-größe := "𝄞𝄞"  +  "ü" ;  // 𝄞
+größe := "𝄞𝄞" + "ü"  // 𝄞
`)
}

@(test)
formatting_a_selection_uses_the_style_of_the_project :: proc(t: ^testing.T) {
	client := start_with_config(t, `{"format": {"braces": "keep"}}`)
	defer testkit.disconnect(client)
	expect_formatting(client, `
 package game

 main :: proc()
 {
-	<sel|a( "𝄞" ,1 )|>
+	a("𝄞", 1)
 	b( )
 }
`)
}

@(test)
formatting_while_typing_sees_the_last_keystroke :: proc(t: ^testing.T) {
	client := start_with_config(t, "{}")
	defer testkit.disconnect(client)
	testkit.type_in_editor(client, `
=== notes.odin
 package game
+
+main :: proc() {
+if a  {
+b( )
+}
+}
`)
	expect_formatting_after_typing(client, "}", `
=== notes.odin
 package game

 main :: proc() {
-if a  {
-b( )
-}<|>
+	if a {
+		b()
+	}
 }
`)
}

@(test)
the_editor_learns_when_to_ask_for_formatting :: proc(t: ^testing.T) {
	client := start_with_config(t, "{}")
	defer testkit.disconnect(client)
	testing.expect(t, client.capabilities.formatting_provider)
	testing.expect(t, client.capabilities.range_formatting_provider)
	typing, formats_while_typing := client.capabilities.on_type_formatting_provider.?
	testing.expect(t, formats_while_typing)
	testing.expect_value(t, typing.first_trigger_character, "\n")
	testing.expect_value(t, len(typing.more_trigger_character), 2)
}

@(test)
formatting_a_selection_separates_the_control_flow_inside_of_it :: proc(t: ^testing.T) {
	client := start_with_config(t, `{"format": {"blank_lines_after_control_flow": 1}}`)
	defer testkit.disconnect(client)
	expect_formatting(client, `
 package game

 main :: proc() {
 <sel|	for {}
+
 	a()|>
 	for {}
 	b()
 }
`)
}
