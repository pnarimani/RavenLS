package integration_tests

import "../../src/lsp"
import "../../src/workspace"
import "../testkit"
import "core:odin/tokenizer"
import "core:os"
import "core:testing"

@(test)
names_of_core_and_vendor_have_the_right_colour :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|game|>

import "core:fmt"
import "core:mem"
import <namespace: declaration defaultLibrary|str|> "core:strings"
import <namespace: declaration|rl|> "vendor:raylib"

<type: declaration|Point|> :: <namespace|rl|>.<type|Vector2|>
<function: declaration|print|> :: <namespace: defaultLibrary|fmt|>.<function: defaultLibrary|println|>

<function: declaration|draw|> :: proc(<parameter: declaration readonly|allocator|>: <namespace: defaultLibrary|mem|>.<struct: defaultLibrary|Allocator|>) {
	<variable: declaration|builder|> := <namespace: defaultLibrary|str|>.<function: defaultLibrary|builder_make|>(<parameter: readonly|allocator|>)
	<namespace: defaultLibrary|str|>.<function: defaultLibrary|builder_destroy|>(&<variable|builder|>)
	if <namespace|rl|>.<function|IsKeyDown|>(.<enum_member|SPACE|>) {
		<function|print|>(<namespace: defaultLibrary|str|>.<function: defaultLibrary|to_string|>(<variable|builder|>))
	}
	<namespace|rl|>.<function|DrawCircleV|>(<type|Point|>{1, 2}, 3, <namespace|rl|>.<variable: readonly|RED|>)
}
`)
}

@(test)
names_in_core_and_vendor_packages_have_a_token :: proc(t: ^testing.T) {
	project, _ := testkit.parse_project("package game\n")
	client := testkit.start_in_process_server(t, project, testkit.default_options())
	defer testkit.stop_server(client)
	for name in ([]string{"core/fmt", "core/strings", "core/odin/parser", "vendor/microui"}) {
		directory, _ := os.join_path({ODIN_ROOT, name}, context.temp_allocator)
		names, coloured := 0, 0
		for path in workspace.list_package_files(directory, workspace.host_target()) {
			content, _ := os.read_entire_file(path, context.temp_allocator)
			code := string(content)
			uri := workspace.uri_from_path(path, context.temp_allocator)
			testkit.notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 1, code}})
			tokens, answered := testkit.request_result(client, "textDocument/semanticTokens/full", lsp.Text_Document_Params{{uri}}, lsp.Semantic_Tokens)
			testkit.notify(client, "textDocument/didClose", lsp.Text_Document_Params{{uri}})
			if !testing.expect(t, answered) {
				return
			}
			starts := make(map[int]bool, context.temp_allocator)
			for range in testkit.token_ranges(client, code, tokens.data) {
				starts[range.start] = true
			}
			scanner: tokenizer.Tokenizer
			tokenizer.init(&scanner, code, path, proc(_: tokenizer.Pos, _: string, _: ..any) {})
			for token := tokenizer.scan(&scanner); token.kind != .EOF; token = tokenizer.scan(&scanner) {
				if token.kind != .Ident || token.text == "_" || token.text == "true" || token.text == "false" || token.text == "nil" {
					continue
				}
				names += 1
				is_directive := token.pos.offset > 0 && code[token.pos.offset - 1] == '#' && starts[token.pos.offset - 1]
				coloured += int(starts[token.pos.offset] || is_directive)
			}
		}
		testing.expectf(t, names > 1000 && coloured * 100 >= names * 99, "%s: %d of %d names are coloured", name, coloured, names)
		free_all(context.temp_allocator)
	}
}
