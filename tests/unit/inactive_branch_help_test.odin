package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
ON_A_MAC :: `
=== ravenls.json5
{"target": "darwin_arm64", "profiles": {
	"editor": {"defines": {"EDITOR": true}},
	"traced": {"target": "windows_amd64", "check_flags": ["-debug"]},
}}
=== window_windows.odin
package game

Caption :: struct { height: int }

open_window :: proc(width: int) -> Caption { return {width} }
=== tools.odin
package game

EDITOR :: #config(EDITOR, false)

when EDITOR {
	Gizmo :: struct { radius: f32 }
	draw_gizmo :: proc() -> Gizmo { return {} }
}
`

@(private = "file")
with_main :: proc(body: string) -> string {
	return testkit.join_source("=== main.odin\npackage game\n\n", body, ON_A_MAC)
}

@(test)
hover_inside_a_branch_reads_it_as_the_build_that_takes_it :: proc(t: ^testing.T) {
	expect_hover(t, with_main("run :: proc() {\n\twhen ODIN_OS == .Windows {\n\t\tbar := open_window(1)\n\t\t_ = b<|>ar\n\t}\n}\n"), "bar: Caption")
	expect_hover(t, with_main("run :: proc() {\n\twhen EDITOR {\n\t\tdot := draw_gizmo()\n\t\t_ = d<|>ot\n\t}\n}\n"), "dot: Gizmo")
	expect_hover(t, with_main("run :: proc() {\n\twhen !EDITOR {\n\t} else {\n\t\tdot := draw_gi<|>zmo()\n\t}\n}\n"), "draw_gizmo :: proc() -> Gizmo")
	expect_hover(t, with_main("when ODIN_DEBUG {\n\ttrace :: proc() -> int { return 1 }\n\tdepth := tra<|>ce()\n}\n"), "trace :: proc() -> int")
	expect_hover(t, with_main("run :: proc() {\n\twhen ODIN_OS == .Windows {\n\t\twhen ODIN_DEBUG {\n\t\t\tbar := open_window(1)\n\t\t\t_ = b<|>ar\n\t\t}\n\t}\n}\n"), "bar: Caption")
}

@(test)
completion_and_signatures_work_inside_a_branch_and_while_it_is_typed :: proc(t: ^testing.T) {
	expect_completions(t, with_main("run :: proc() {\n\twhen ODIN_OS == .Windows {\n\t\tbar := open_window(1)\n\t\tbar.<|>\n\t}\n}\n"), {"height"})
	expect_completions(t, with_main("run :: proc() {\n\twhen EDITOR {\n\t\tdraw_<|>\n\t}\n}\n"), {"draw_gizmo"})
	expect_completions(t, with_main("run :: proc() {\n\twhen ODIN_OS == .Windows {\n\t\tbar := open_window(1)\n\t\tif bar.<|>\n"), {"height"})
	expect_signatures(t, with_main("run :: proc() {\n\twhen ODIN_OS == .Windows {\n\t\topen_window(<|>)\n\t}\n}\n"), "open_window(<|width: int|>) -> Caption")
	expect_definition(t, `
=== main.odin
package game

run :: proc() {
	when ODIN_OS == .Windows {
		open_<|>window()
	}
}
=== window_windows.odin
package game

<def|open_window|> :: proc() {}
=== ravenls.json5
{"target": "darwin_arm64"}
`)
}

@(test)
code_outside_a_branch_and_branches_nothing_takes_are_read_as_before :: proc(t: ^testing.T) {
	expect_completions(t, with_main("run :: proc() {\n\tdraw_<|>\n}\n"), excludes = {"draw_gizmo"})
	expect_completions(t, with_main("run :: proc() {\n\twhen ODIN_OS == .Darwin {\n\t\topen_<|>\n\t}\n}\n"), excludes = {"open_window"})
	expect_no_hover(t, with_main("run :: proc() {\n\twhen false {\n\t\topen_w<|>indow(1)\n\t}\n}\n"))
}

@(test)
every_branch_is_highlighted_and_hinted_as_a_build_that_takes_it :: proc(t: ^testing.T) {
	expect_tokens(t, `
=== main.odin
package <namespace: declaration|game|>

<function: declaration|run|> :: proc() {
	when <variable: readonly defaultLibrary|ODIN_OS|> == .<enum_member: defaultLibrary|Windows|> {
		<variable: declaration|bar|> := <function|open_window|>(1)
		_ = <variable|bar|>.<property|height|>
	} else {
		<variable: declaration|other|> := 1
		_ = <variable|other|>
	}
}
=== window_windows.odin
package game

Caption :: struct { height: int }

open_window :: proc(width: int) -> Caption { return {width} }
=== ravenls.json5
{"target": "darwin_arm64"}
`)
	expect_hints(t, `
=== main.odin
package game

run :: proc() {
	when ODIN_OS == .Windows {
		bar«: Caption» := open_window(1)
	} else {
		other«: int» := count()
	}
}

count :: proc() -> int { return 1 }
=== window_windows.odin
package game

Caption :: struct { height: int }

open_window :: proc(width: int) -> Caption { return {width} }
=== ravenls.json5
{"target": "darwin_arm64", "inlay_hints": {"declaration_types": true}}
`)
}
