package integration_tests

import "core:testing"

@(private = "file")
CONFIG :: `
=== ravenls.json
{"target": "darwin_arm64", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`

@(test)
a_file_the_target_skips_gets_the_same_help :: proc(t: ^testing.T) {
	source := `
=== window_windows.odin
package game

import "core:strings"

open :: proc(title: string) {
	shouted := strings.to_up<|>per(title)
	handle: Handle
	handle.width = 1
}
=== handle_windows.odin
package game

Handle :: struct { width: int }
` + CONFIG
	expect_hover(t, source, "to_upper :: proc(")
}

@(test)
a_half_typed_file_the_target_skips_still_completes :: proc(t: ^testing.T) {
	expect_completions(t, `
=== window_windows.odin
package game

open :: proc() {
	handle: Handle
	if handle.<|>
=== handle_windows.odin
package game

Handle :: struct { width: int }
=== ravenls.json
{"target": "darwin_arm64"}
`, includes = {"width"})
}

@(test)
a_half_typed_branch_completes_what_only_its_profile_declares :: proc(t: ^testing.T) {
	expect_completions(t, `
=== main.odin
package game

when #config(EDITOR, false) {
	Panel :: struct { rows: int }
}

run :: proc() {
	when #config(EDITOR, false) {
		panel: Panel
		panel.<|>
` + CONFIG, includes = {"rows"})
}

@(test)
a_call_in_a_skipped_branch_shows_its_signature :: proc(t: ^testing.T) {
	expect_signatures(t, `
=== main.odin
package game

run :: proc() {
	when ODIN_OS == .Windows {
		open(<|>)
	}
}
=== open_windows.odin
package game

open :: proc(title: string) {}
` + CONFIG, "open(<|title: string|>)")
}

@(test)
rename_from_a_skipped_branch_reaches_the_file_that_declares_it :: proc(t: ^testing.T) {
	expect_rename(t, "Frame", `
=== main.odin
 package game

 run :: proc() {
 	when ODIN_OS == .Windows {
-		window: Win<|>dow
+		window: Frame
 	}
 }
=== window_windows.odin
 package game

-Window :: struct {}
+Frame :: struct {}
=== ravenls.json
 {"target": "darwin_arm64"}
`)
}
