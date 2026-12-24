package integration_tests

import "../../src/lsp"
import "../../src/workspace"
import "../testkit"
import "core:encoding/json"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
COPIED :: []string{"core/strings", "core/encoding/json", "core/text/match", "vendor/stb/easy_font"}

@(private = "file")
PROGRAM :: `
package game

import "core:fmt"
import "deps:easy_font"
import "deps:strings"
import "deps:json"
import "deps:match"

main :: proc() {
	_, _ = json.marshal(strings.to_upper("a"))
	fmt.println(easy_font.width("a"), match.MAX_CAPTURES)
}
`

@(test)
copies_of_real_libraries_become_a_collection_that_the_compiler_accepts :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project("\n=== main.odin\npackage game\n")
	testing.expect_value(t, problem, "")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	for library in COPIED {
		copied := library[strings.index_byte(library, '/') + 1:]
		source, _ := os.join_path({ODIN_ROOT, library}, context.allocator)
		name := os.base(copied)
		target := testkit.path_in(directory, testkit.join_source("third_party/deps/", name))
		testing.expect_value(t, os.make_directory_all(target), nil)
		for path in workspace.list_package_files(source, workspace.host_target()) {
			copy_as_another_package(t, path, testkit.path_in(target, os.base(path)))
		}
	}
	testkit.write_file(directory, "main.odin", PROGRAM)

	client := testkit.start_server_in(t, directory, testkit.default_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", PROGRAM)
	lines := strings.split_lines(PROGRAM)
	for line, number in lines {
		if !strings.has_prefix(line, "import ") {
			continue
		}
		titles := titles_at(client, u32(number))
		if strings.contains(line, "core:") {
			testing.expectf(t, len(titles) == 0, "%s offers %q", line, titles)
		} else {
			testing.expectf(t, len(titles) == 1 && titles[0] == `Add collection "deps": "third_party/deps"`, "%s offers %q", line, titles)
		}
	}

	action, offered := add_action_at(client, 4)
	if !testing.expect(t, offered) {
		return
	}
	command := action.command.?
	_, answered := testkit.request_result(client, "workspace/executeCommand", lsp.Execute_Command_Params{command.command, command.arguments}, json.Value)
	testing.expect(t, answered)
	config := testkit.read_file(directory, workspace.CONFIG_NAME)
	testing.expect_value(t, config, "{\n\t\"collections\": {\"deps\": \"third_party/deps\"}\n}\n")

	collection := testkit.join_source("-collection:deps=", testkit.path_in(directory, "third_party/deps"))
	_, output, errors, run_error := os.process_exec({command = {"odin", "check", directory, "-no-entry-point", collection}}, context.allocator)
	testing.expectf(t, run_error == nil && len(errors) == 0, "%s%s", output, errors)

	for number in 4 ..< 8 {
		testing.expectf(t, len(titles_at(client, u32(number))) == 0, "%s is still offered", lines[number])
	}
	expect_definition_below(t, client, "\t_, _ = json.marshal(strings.to_up", "third_party/deps/strings/")
}

@(private = "file")
copy_as_another_package :: proc(t: ^testing.T, from, to: string) {
	code, error := os.read_entire_file(from, context.allocator)
	testing.expect_value(t, error, nil)
	lines := strings.split_lines(string(code))
	for &line in lines {
		if strings.has_prefix(line, "package ") {
			line = testkit.join_source(line, "_copied")
			break
		}
	}
	testing.expect_value(t, os.write_entire_file(to, strings.join(lines, "\n")), nil)
}

@(private = "file")
titles_at :: proc(client: ^testkit.Client, line: u32) -> []string {
	titles := make([dynamic]string)
	for action in actions_at(client, line) {
		if strings.has_prefix(action.title, "Add collection") {
			append(&titles, action.title)
		}
	}
	return titles[:]
}

@(private = "file")
add_action_at :: proc(client: ^testkit.Client, line: u32) -> (lsp.Code_Action, bool) {
	for action in actions_at(client, line) {
		if strings.has_prefix(action.title, "Add collection") {
			return action, true
		}
	}
	return {}, false
}

@(private = "file")
actions_at :: proc(client: ^testkit.Client, line: u32) -> []lsp.Code_Action {
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "main.odin")},
		range         = {{line, 3}, {line, 3}},
	}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	return actions
}

@(private = "file")
expect_definition_below :: proc(t: ^testing.T, client: ^testkit.Client, typed_up_to, folder: string) {
	for line, number in strings.split_lines(PROGRAM) {
		if !strings.has_prefix(line, typed_up_to) {
			continue
		}
		params := lsp.Text_Document_Position_Params{{testkit.uri_in(client, "main.odin")}, {u32(number), u32(len(typed_up_to))}}
		found, _ := testkit.request_result(client, "textDocument/definition", params, []lsp.Location)
		testing.expectf(t, len(found) == 1 && strings.contains(found[0].uri, folder), "got %v", found)
		return
	}
	testing.expect(t, false, "the program has no such line")
}
