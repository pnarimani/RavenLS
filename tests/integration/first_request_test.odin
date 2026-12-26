package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:slice"
import "core:testing"

@(private = "file")
FILES_OPENED :: 60

@(test)
answers_asked_while_names_are_looked_up_are_the_same_as_afterwards :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client, files := start_for_real_code(t)
	defer testkit.disconnect(client)
	for file, i in files[:min(FILES_OPENED, len(files))] {
		code := file.code if i % 2 == 0 else file.code[:len(file.code) / 2]
		testkit.notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{file.uri, "odin", 1, code}})
		first := tokens_of(client, file.uri)
		second := tokens_of(client, file.uri)
		testing.expectf(t, slice.equal(first, second), "%s is read differently the second time", file.path)
		testkit.notify(client, "textDocument/didClose", lsp.Text_Document_Params{{file.uri}})
	}
}

@(private = "file")
tokens_of :: proc(client: ^testkit.Client, uri: string) -> []u32 {
	tokens, _ := testkit.request_result(client, "textDocument/semanticTokens/full", lsp.Text_Document_Params{{uri}}, lsp.Semantic_Tokens)
	return tokens.data
}
