package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
ON_A_MAC :: `
=== ravenls.json5
{"target": "darwin_arm64"}
=== common.odin
package game

Player :: struct { health: int }
=== window_windows.odin
package game

// The title bar.
Caption :: struct { height: int }

open_window :: proc(width: int) -> Caption { return {width} }
`

@(private = "file")
on_a_mac :: proc(file: string) -> string {
	return testkit.join_source(ON_A_MAC, file)
}

@(test)
hover_reads_a_file_for_another_system_as_that_system_builds_it :: proc(t: ^testing.T) {
	expect_hover(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc(player: ^Player) {\n\tbar := open_window(1)\n\tb<|>ar.height = player.health\n}\n"), "bar: Caption")
	expect_hover(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc() {\n\topen_<|>window(1)\n}\n"), "open_window :: proc(width: int) -> Caption")
	expect_hover(t, on_a_mac("=== input_windows.odin\npackage game\n\nlimit :: 3\n\nread :: proc() -> int { return lim<|>it }\n"), "limit :: 3")
	expect_hover(t, on_a_mac("=== tagged.odin\n#+build windows\npackage game\n\nlimit :: 3\n\nread :: proc() -> int { return lim<|>it }\n"), "limit :: 3")
}

@(test)
definition_completion_and_signatures_work_in_a_file_for_another_system :: proc(t: ^testing.T) {
	expect_definition(t, `
=== ravenls.json5
{"target": "darwin_arm64"}
=== window_windows.odin
package game

<def|open_window|> :: proc() {}
=== input_windows.odin
package game

read :: proc() { open_<|>window() }
`)
	expect_completions(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc() {\n\topen_<|>\n}\n"), {"open_window"})
	expect_completions(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc() {\n\tbar := open_window(1)\n\tbar.<|>\n}\n"), {"height"})
	expect_signatures(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc() { open_window(<|>) }\n"), "open_window(<|width: int|>) -> Caption")
}

@(test)
highlights_tokens_and_hints_work_in_a_file_for_another_system :: proc(t: ^testing.T) {
	expect_highlights(t, on_a_mac(`=== input_windows.odin
package game

read :: proc() {
	<write|bar|> := open_window(1)
	_ = <read|b<|>ar|>
}
`))
	expect_tokens(t, `
=== input_windows.odin
package <namespace: declaration|game|>

<function: declaration|read|> :: proc() {
	<function|open_window|>()
}
=== window_windows.odin
package game

open_window :: proc() {}
=== ravenls.json5
{"target": "darwin_arm64"}
`)
	expect_hints(t, `
=== input_windows.odin
package game

read :: proc() {
	bar«: Caption» := open_window(«width:»1, «height:»2)
}
=== window_windows.odin
package game

Caption :: struct { height: int }

open_window :: proc(width, height: int) -> Caption { return {height} }
=== ravenls.json5
{"target": "darwin_arm64", "inlay_hints": {"declaration_types": true}}
`)
}

@(test)
a_half_typed_file_for_another_system_is_still_understood :: proc(t: ^testing.T) {
	expect_completions(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc() {\n\tbar := open_window(1)\n\tif bar.<|>\n"), {"height"})
	expect_hover(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc() {\n\tbar := open_window(1)\n\tfor {{ b<|>ar\n"), "bar: Caption")
}

@(test)
a_profile_decides_how_an_excluded_file_is_read :: proc(t: ^testing.T) {
	expect_hover(t, `
=== ravenls.json5
{"target": "darwin_arm64", "profiles": {"server": {"target": "linux_amd64", "defines": {"PORT": 8080}}}}
=== net_linux.odin
package game

PORT :: #config(PORT, 1)

listen :: proc() -> int { return PO<|>RT }
`, "8080")
}

@(test)
a_completion_item_of_an_excluded_file_still_finds_its_documentation :: proc(t: ^testing.T) {
	expect_completion_item(t, on_a_mac("=== input_windows.odin\npackage game\n\nread :: proc() {\n\tCapt<|>\n}\n"), "Caption", {kind = .Struct, detail = "struct", documentation = "The title bar."})
}

@(private = "file")
SYSTEM_PACKAGES :: `
=== render/common.odin
package render

Canvas :: struct {}
drop_frame :: proc(canvas: ^Canvas) {}

when ODIN_OS == .Darwin {
	drop_retina :: proc(canvas: ^Canvas) {}
}

when #config(METAL, ODIN_OS == .Darwin) {
	drop_metal :: proc(canvas: ^Canvas) {}
}
=== render/window_darwin.odin
package render

drop_dock :: proc(canvas: ^Canvas) {}
=== apple/apple.odin
#+build darwin
package apple

drop_apple :: proc() {}
`

@(test)
nothing_is_suggested_that_does_not_compile_where_the_file_does :: proc(t: ^testing.T) {
	source := testkit.join_source("=== input_windows.odin\npackage game\n\nimport \"render\"\n\nread :: proc(canvas: ^render.Canvas) {\n\tdro<|>\n}\n", SYSTEM_PACKAGES)
	client := testkit.start_indexed_server(t, source, `"target": "darwin_arm64"`)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"render.drop_frame"}, {"render.drop_retina", "render.drop_dock", "render.drop_metal", "apple.drop_apple"})

	methods := testkit.join_source("=== input_windows.odin\npackage game\n\nimport \"render\"\n\nread :: proc(canvas: ^render.Canvas) {\n\tcanvas.<|>\n}\n", SYSTEM_PACKAGES)
	member_client := testkit.start_indexed_server(t, methods, `"target": "darwin_arm64"`)
	defer testkit.stop_server(member_client)
	expect_completions(member_client, methods, {"drop_frame"}, {"drop_retina", "drop_dock", "drop_metal"})
}
