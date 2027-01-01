package unit_tests

import "../../src/lsp"
import "../../src/workspace"
import "../testkit"
import "core:encoding/json"
import "core:strings"
import "core:testing"

@(private = "file")
CODE :: "package game\n\n@(hot, cold)\nupdate :: proc() {}\n\n@(hot)\ndraw :: proc() {}\n"

@(private = "file")
unknown :: proc(name: string, line, start: u32) -> lsp.Diagnostic {
	message := strings.concatenate({"Unknown attribute element name '", name, "'\n\tDid you forget to use the build flag '-ignore-unknown-attributes' or '-custom-attribute:", name, "'?"}, context.temp_allocator)
	return {range = {{line, start}, {line, start + u32(len(name))}}, message = message}
}

@(private = "file")
offered_at :: proc(client: ^testkit.Client, range: lsp.Range, diagnostics: []lsp.Diagnostic) -> []lsp.Code_Action {
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "main.odin")},
		range         = range,
	}
	params.ctx.only = {lsp.QUICK_FIX}
	params.ctx.diagnostics = diagnostics
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	return actions
}

@(private = "file")
titles_of :: proc(actions: []lsp.Code_Action) -> string {
	titles := make([dynamic]string, context.temp_allocator)
	for action in actions {
		append(&titles, action.title)
	}
	return strings.join(titles[:], "; ", context.temp_allocator)
}

@(private = "file")
start :: proc(t: ^testing.T, settings := "") -> ^testkit.Client {
	client := testkit.start_indexed_server(t, "\n=== main.odin\npackage game\n", settings)
	testkit.open_document(client, "main.odin", CODE)
	return client
}

@(test)
every_unknown_attribute_at_the_cursor_is_offered_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t)
	defer testkit.disconnect(client)
	diagnostics := []lsp.Diagnostic{unknown("hot", 2, 2), unknown("cold", 2, 7), unknown("hot", 5, 2)}

	at_one := offered_at(client, {{2, 3}, {2, 3}}, diagnostics)
	testing.expect_value(t, titles_of(at_one), `Add custom attribute "hot"`)
	if len(at_one) == 1 {
		testing.expect_value(t, len(at_one[0].diagnostics), 1)
		testing.expect(t, !at_one[0].is_preferred)
	}
	everywhere := offered_at(client, {{0, 0}, {7, 0}}, diagnostics)
	testing.expect_value(t, titles_of(everywhere), `Add custom attribute "hot"; Add custom attribute "cold"`)
	if len(everywhere) == 2 {
		testing.expect_value(t, len(everywhere[0].diagnostics), 2)
	}
}

@(test)
no_attribute_is_offered_without_its_error :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t)
	defer testkit.disconnect(client)
	testing.expect_value(t, titles_of(offered_at(client, {{2, 3}, {2, 3}}, nil)), "")
	testing.expect_value(t, titles_of(offered_at(client, {{3, 0}, {3, 0}}, {unknown("hot", 2, 2)})), "")
	other := lsp.Diagnostic{range = {{2, 2}, {2, 5}}, message = "Only a variable at file scope can have a 'hot'"}
	testing.expect_value(t, titles_of(offered_at(client, {{2, 3}, {2, 3}}, {other})), "")
	testing.expect_value(t, titles_of(offered_at(client, {{2, 3}, {2, 3}}, {unknown("a-b", 2, 2)})), "")
}

@(test)
an_attribute_in_the_settings_is_not_offered_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t, `"custom_attributes": ["hot"]`)
	defer testkit.disconnect(client)
	actions := offered_at(client, {{2, 0}, {2, 12}}, {unknown("hot", 2, 2), unknown("cold", 2, 7)})
	testing.expect_value(t, titles_of(actions), `Add custom attribute "cold"`)
}

@(test)
the_command_writes_the_attribute_and_refuses_what_is_not_a_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t, `"custom_attributes": ["cold"]`)
	defer testkit.disconnect(client)
	run :: proc(client: ^testkit.Client, name: string) -> lsp.Message {
		object := make(json.Object)
		document := make(json.Object)
		document["uri"] = json.String(testkit.uri_in(client, "main.odin"))
		object["textDocument"] = document
		object["name"] = json.String(name)
		arguments := make([]json.Value, 1)
		arguments[0] = object
		request := testkit.send_request(client, "workspace/executeCommand", lsp.Execute_Command_Params{"ravenls.addCustomAttribute", arguments})
		answer, _ := testkit.wait_for_answer(client, request)
		return answer
	}
	refused := run(client, "a,b")
	testing.expect(t, refused.error != "")
	answer := run(client, "hot")
	testing.expect_value(t, answer.error, "")
	written := testkit.read_file(client.directory, workspace.CONFIG_NAME)
	testing.expectf(t, strings.contains(written, `["cold", "hot"]`), "got %q", written)
}
