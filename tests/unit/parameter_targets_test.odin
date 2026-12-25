package unit_tests

import "core:testing"

@(test)
parameters_of_another_target_are_deleted :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
=== game/a_windows.odin
 package game

 Handle :: struct { id: int }

-open :: proc(path: Handle, <|>flags: int) -> int {
+open :: proc(path: Handle) -> int {
 	return path.id
 }

 next :: proc() -> int { return 1 }

 run :: proc() {
 	handle := Handle{}
-	_ = open(handle, 1)
-	_ = open(handle, next())
+	_ = open(handle)
+	_ = next()
+	_ = open(handle)
 }
`, is_indexed = true)
}

@(test)
parameters_of_another_target_that_are_used_are_kept :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "'flags' is still used", `
=== game/a_windows.odin
 package game

 open :: proc(<|>flags: int) -> int {
 	return flags + 1
 }
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "'next()' has effects", `
=== game/a_windows.odin
 package game

 open :: proc(<|>a: int) {}

 next :: proc() -> int { return 1 }

 run :: proc() {
 	for _ in 0 ..< 2 {
 	}
 	if true && open(next()) == {} {}
 }
`, is_indexed = true)
}

@(test)
parameters_are_extracted_for_another_target :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "value", diff = `
=== game/a_windows.odin
 package game

 LIMIT :: 8

-open :: proc(flags: int) -> int {
-	return flags + <sel|LIMIT * 2|>
+open :: proc(flags: int, value: int) -> int {
+	return flags + value
 }

 run :: proc() {
-	_ = open(1)
+	_ = open(1, LIMIT * 2)
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "it uses the local 'x'", `
=== game/a_windows.odin
 package game

 open :: proc(flags: int) -> int {
 	x := flags
 	return <sel|x * 2|>
 }
`, is_indexed = true)
}

@(test)
parameters_of_a_group_with_an_unknown_member_are_kept :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "a member of a procedure group cannot be read", `
 package game

 one :: proc(a: int, <|>b: int) {}

 all :: proc{one, gone}
`, is_indexed = true)
}

@(test)
parameters_passed_in_a_branch_for_another_target_leave_code_that_compiles_there :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
=== limits/limits.odin
 package limits

 MAX :: 3
=== game/a.odin
 package game

-import "../limits"
-
-open :: proc(<|>flags: int) {}
+open :: proc() {}

 run :: proc() {
 	when ODIN_OS == .Windows {
 		x := 2
-		open(x)
-		open(limits.MAX)
+		_ = x
+		open()
+		open()
 	}
 }
`, is_indexed = true)
}
