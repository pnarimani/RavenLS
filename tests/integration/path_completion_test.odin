package integration_tests

import "../testkit"
import "core:testing"

@(test)
real_collections_offer_their_packages_and_files :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package game\n", odin_root = ODIN_ROOT)
	defer testkit.disconnect(client)
	expect_completions(client, "=== a.odin\npackage a\n\nimport \"core:<|>\"\n", includes = {"strings", "encoding/json", "sys/posix"}, excludes = {"sys/wasm/js", "raylib", "core:strings"})
	expect_completions(client, "=== b.odin\npackage a\n\nimport \"vendor:ray<|>\"\n", includes = {"raylib"}, excludes = {"box3d"})
	expect_completions(client, "=== c.odin\npackage a\n\nimport \"ray<|>\"\n", includes = {"vendor:raylib"})
}
