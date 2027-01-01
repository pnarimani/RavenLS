package unit_tests

import "../../src/lsp"
import "core:testing"

@(test)
quick_fixes_and_refactorings_work_inside_a_branch_the_active_build_skips :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
=== main.odin
 package game
 
 run :: proc() {
 	when ODIN_OS == .Windows {
-		caption := Caption{<|>}
+		caption := Caption{
+			height = 0,
+		}
 		_ = caption
 	}
 }
=== window_windows.odin
 package game
 
 Caption :: struct { height: int }
=== ravenls.json5
 {"target": "darwin_arm64"}
`)
	expect_refactoring(t, EXTRACT, name = "doubled", diff = `
=== main.odin
 package game
 
 run :: proc(count: int) {
 	when EDITOR {
-		print(<sel|count * 2|>)
+		doubled := count * 2
+		print(doubled)
 	}
 }
 
 EDITOR :: #config(EDITOR, false)
 
 print :: proc(value: int) {}
=== ravenls.json5
 {"target": "darwin_arm64", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`)
}

@(test)
rename_follows_a_name_into_branches_that_only_a_profile_takes :: proc(t: ^testing.T) {
	expect_rename(t, "total", `
=== main.odin
 package game
 
-co<|>unt := 1
+total := 1
 
 when #config(EDITOR, false) {
-	draw :: proc() -> int { return count }
+	draw :: proc() -> int { return total }
 }
=== ravenls.json5
 {"target": "darwin_arm64", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`)
	expect_rename(t, "Bar", `
=== main.odin
 package game
 
 run :: proc() {
 	when ODIN_OS == .Windows {
-		x: Cap<|>tion
+		x: Bar
 	}
 }
=== window_windows.odin
 package game
 
-Caption :: struct { height: int }
+Bar :: struct { height: int }
=== ravenls.json5
 {"target": "darwin_arm64"}
`)
}

@(test)
rename_is_refused_when_a_profile_already_has_the_new_name :: proc(t: ^testing.T) {
	expect_refused_rename(t, "helper", "already declared", `
=== main.odin
package game

val<|>ue := 1

when #config(EDITOR, false) {
	helper :: 2
}
=== ravenls.json5
{"target": "darwin_arm64", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`)
}

@(test)
rename_reaches_the_declaration_that_only_a_profile_compiles :: proc(t: ^testing.T) {
	expect_rename(t, "pace", `
=== main.odin
 package game
 
 when #config(EDITOR, false) {
-	speed :: 2
+	pace :: 2
 } else {
-	speed :: 1
+	pace :: 1
 }
 
-value := sp<|>eed
+value := pace
=== ravenls.json5
 {"target": "darwin_arm64", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`)
}

@(test)
renaming_a_field_reaches_the_type_that_only_a_profile_builds :: proc(t: ^testing.T) {
	expect_rename(t, "extent", `
=== main.odin
 package game
 
 run :: proc(shape: Shape) -> int {
-	return shape.si<|>ze
+	return shape.extent
 }
=== shape.odin
 package game
 
 when #config(EDITOR, false) {
 	Shape :: struct {
-		size: int,
+		extent: int,
 		label: string,
 	}
 } else {
 	Shape :: struct {
-		size: int,
+		extent: int,
 	}
 }
=== ravenls.json5
 {"target": "darwin_arm64", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`)
}

@(test)
a_use_that_only_a_profile_can_resolve_is_renamed_with_it :: proc(t: ^testing.T) {
	expect_rename(t, "health", `
=== main.odin
 package game
 
-Player :: struct { h<|>p: int }
+Player :: struct { health: int }
=== tools.odin
 package game
 
 when #config(EDITOR, false) {
 	current :: proc() -> Player { return {} }
 
-	draw :: proc() -> int { return current().hp }
+	draw :: proc() -> int { return current().health }
 }
=== ravenls.json5
 {"target": "darwin_arm64", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`)
}

@(test)
an_edit_in_a_branch_must_fit_every_build_that_takes_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "runs something at the end of the block", `
=== run.odin
package game

run :: proc() {
	when ODIN_OS != .Darwin {
		if <sel|negate(lock())|> {}
	}
}

negate :: proc(value: bool) -> bool { return !value }
=== lock_windows.odin
package game

lock :: proc() -> bool { return true }
=== lock_js.odin
package game

lock :: proc() -> bool { return true }
=== lock_linux.odin
package game

@(deferred_none = unlock)
lock :: proc() -> bool { return true }
unlock :: proc() {}
=== ravenls.json5
{"target": "darwin_arm64"}
`)
	expect_refused_refactoring(t, FILL, "would change it differently", `
=== run.odin
package game

run :: proc() {
	when ODIN_OS != .Darwin {
		caption := Caption{<|>}
	}
}
=== caption_windows.odin
package game

Caption :: struct { height: int }
=== caption_js.odin
package game

Caption :: struct { height: int }
=== caption_linux.odin
package game

Caption :: struct { width: int }
=== ravenls.json5
{"target": "darwin_arm64"}
`, kind = lsp.REFACTOR)
}
