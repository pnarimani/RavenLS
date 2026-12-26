package unit_tests

import "core:testing"

@(test)
code_for_uefi_is_the_code_of_a_uefi_target :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== ravenls.json
{"target": "uefi_amd64"}
=== main.odin
package game

when ODIN_OS == .UEFI {
	<def|LIMIT|> :: 1
} else {
	LIMIT :: 2
}

main :: proc() {
	_ = <ref|LIMIT|>
	_ = <ref|boot|>
}
=== boot_uefi.odin
package game

<def|boot|> :: 1
=== boot_windows.odin
package game

boot :: 2
`)
}

@(test)
the_new_names_of_the_compiler_are_known :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc() {
	<type: untyped bool|__ODIN_INTERNAL_BY_REFERENCE|>
}
`)
	expect_completions(t, "package game\n\nmain :: proc() {\n\tif ODIN_OS == .<|>\n}\n", {"UEFI", "Windows", "Freestanding"})
	expect_completions(t, "package game\n\nimport \"base:runtime\"\n\nmain :: proc() {\n\tc: runtime.Calling_Convention = .<|>\n}\n", {"COM", "Vector_Call"})
}

@(test)
the_com_calling_convention_is_offered_and_shown :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nRelease :: proc \"<|>\" (this: rawptr)\n", {"com", "contextless"})
	expect_resolution(t, `
package game

main :: proc(release: proc "com" (this: rawptr)) {
	<type: proc "com" (rawptr)|release|>
}
`)
}
