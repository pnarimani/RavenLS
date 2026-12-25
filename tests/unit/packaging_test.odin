package unit_tests

import "../../src/server"
import "core:encoding/json"
import "core:testing"

@(test)
the_server_and_the_plugins_carry_one_version :: proc(t: ^testing.T) {
	manifest: struct {
		version: string,
	}
	error := json.unmarshal(#load("../../editors/vscode/package.json"), &manifest, allocator = context.temp_allocator)
	testing.expect_value(t, error, nil)
	testing.expect_value(t, manifest.version, server.VERSION)
}
