package unit_tests

import "../../src/lsp"
import "../../src/request"
import "../../src/text"
import "../../src/workspace"
import "../testkit"
import "core:slice"
import "core:testing"

@(private = "file")
Use_Params :: struct {
	text_document: lsp.Text_Document_Identifier `json:"textDocument"`,
	directories:   []string,
}

@(private = "file")
Used :: struct {
	names: []string,
	edits: []lsp.Text_Edit,
}

@(private = "file")
METHODS := []request.Method{request.method("test/useImports", use_imports)}

@(private = "file")
USES := []request.Feature{{methods = METHODS}}

@(private = "file")
use_imports :: proc(ctx: ^request.Context, params: Use_Params) -> Used {
	names, edits := request.use_imports(ctx, ctx.file, params.directories)
	return {names, edits}
}

@(private = "file")
Use :: struct {
	folders: []string,
	names:   []string,
	before:  string,
	after:   string,
}

@(private = "file")
expect_uses :: proc(t: ^testing.T, uses: []Use, loc := #caller_location) {
	context.allocator = context.temp_allocator
	client := start_indexed_server(t, `
=== start.odin
package start
=== shapes/shapes.odin
package shapes
=== other/strings/strings.odin
package strings
=== my-lib/lib.odin
package lib
=== game/names.odin
package game

json: int
`, features = USES, loc = loc)
	defer testkit.disconnect(client)
	testkit.open_document(client, "game/a.odin", "")
	for use in uses {
		testkit.change_document(client, "game/a.odin", use.before)
		directories := make([]string, len(use.folders))
		for folder, i in use.folders {
			root := testkit.fixture_root() if folder[0] == '/' else client.directory
			directories[i] = workspace.canonical_path(testkit.path_in(root, folder[1:] if folder[0] == '/' else folder))
		}
		params := Use_Params{{testkit.uri_in(client, "game/a.odin")}, directories}
		used, _ := testkit.request_result(client, "test/useImports", params, Used, loc)
		code, _ := text.apply_edits(use.before, used.edits, client.encoding)
		testing.expectf(t, slice.equal(used.names, use.names), "%v has the names %v instead of %v", use.folders, used.names, use.names, loc = loc)
		testing.expectf(t, code == use.after, "the imports are different.\n--- expected\n%s\n--- actual\n%s", use.after, code, loc = loc)
	}
}

@(test)
a_package_that_is_imported_already_is_used_as_it_is :: proc(t: ^testing.T) {
	plain :: "package game\n\nimport \"core:strings\"\n"
	renamed :: "package game\n\nimport str \"core:strings\"\nimport \"../shapes\"\n"
	expect_uses(t, {
		{{"/core/strings"}, {"strings"}, plain, plain},
		{{"/core/strings", "shapes"}, {"str", "shapes"}, renamed, renamed},
	})
}

@(test)
an_import_without_a_name_does_not_count_as_imported :: proc(t: ^testing.T) {
	expect_uses(t, {
		{{"/core/strings"}, {"strings"}, "package game\n\nimport _ \"core:strings\"\n", "package game\n\nimport \"core:strings\"\nimport _ \"core:strings\"\n"},
	})
}

@(test)
an_import_gets_another_name_if_its_own_is_taken :: proc(t: ^testing.T) {
	expect_uses(t, {
		{{"/core/strings"}, {"core_strings"}, "package game\n\nimport \"../other/strings\"\n", "package game\n\nimport core_strings \"core:strings\"\nimport \"../other/strings\"\n"},
		{{"/core/strings"}, {"core_strings"}, "package game\n\nstrings: int\n", "package game\n\nimport core_strings \"core:strings\"\n\nstrings: int\n"},
		{{"/core/encoding/json"}, {"encoding_json"}, "package game\n", "package game\n\nimport encoding_json \"core:encoding/json\"\n"},
		{{"/core/strings", "other/strings"}, {"strings", "other_strings"}, "package game\n", "package game\n\nimport \"core:strings\"\n\nimport other_strings \"../other/strings\"\n"},
		{{"my-lib"}, {"lib"}, "package game\n", "package game\n\nimport lib \"../my-lib\"\n"},
	})
}

@(test)
several_new_imports_share_one_block :: proc(t: ^testing.T) {
	expect_uses(t, {
		{{"shapes", "/core/strings", "/core/fmt"}, {"shapes", "strings", "fmt"}, "package game\n\nx := 1\n", "package game\n\nimport \"core:fmt\"\nimport \"core:strings\"\n\nimport \"../shapes\"\n\nx := 1\n"},
		{{"/core/strings", "/core/fmt"}, {"strings", "fmt"}, "package game\n\nimport \"core:bytes\"\nimport \"core:time\"\n", "package game\n\nimport \"core:bytes\"\nimport \"core:fmt\"\nimport \"core:strings\"\nimport \"core:time\"\n"},
		{{"/core/strings", "/core/fmt"}, {"strings", "fmt"}, "package game\n\nimport \"core:time\"\n", "package game\n\nimport \"core:fmt\"\nimport \"core:strings\"\nimport \"core:time\"\n"},
		{{"/core/strings", "/core/strings"}, {"strings", "strings"}, "package game\r\n\r\nx := 1\r\n", "package game\r\n\r\nimport \"core:strings\"\r\n\r\nx := 1\r\n"},
		{{"/core/strings"}, {"strings"}, "package game\r\n\r\nimport \"core:time\"\r\n", "package game\r\n\r\nimport \"core:strings\"\r\nimport \"core:time\"\r\n"},
	})
}

@(test)
a_folder_without_a_package_cannot_be_imported :: proc(t: ^testing.T) {
	expect_uses(t, {{{"nowhere", "/core/strings"}, {"", "strings"}, "package game\n", "package game\n\nimport \"core:strings\"\n"}})
}
