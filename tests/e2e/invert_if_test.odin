package e2e_tests

import "core:testing"

@(test)
invert_if_turns_a_check_into_an_early_return_in_unsaved_code :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

greet :: proc(ready: bool) {
}
`)
	defer stop_server(client)
	type_in_editor(client, `
 package game
 
 greet :: proc(ready: bool) {
+	if ready {
+		wave()
+	}
 }
+
+wave :: proc() {}
`)
	expect_refactoring(client, "Invert if", `
 package game
 
 greet :: proc(ready: bool) {
-	i<|>f ready {
-		wave()
-	}
+	if !ready {
+		return
+	}
+	wave()
 }
 
 wave :: proc() {}
`)
}

@(test)
invert_if_counts_columns_in_utf_16 :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

greet :: proc(ready: bool) {
	name := "ðŸ˜€"; if ready { wave(name) } else { rest() }
}

wave :: proc(name: string) {}
rest :: proc() {}
`)
	defer stop_server(client)
	expect_refactoring(client, "Invert if", `
 package game
 
 greet :: proc(ready: bool) {
-	name := "ðŸ˜€"; i<|>f ready { wave(name) } else { rest() }
+	name := "ðŸ˜€"; if !ready { rest() } else { wave(name) }
 }
 
 wave :: proc(name: string) {}
 rest :: proc() {}
`)
}

@(test)
invert_if_says_why_it_cannot_leave_early :: proc(t: ^testing.T) {
	source := `
package game

count :: proc(ready: bool) -> (total: int) {
	i<|>f ready {
		defer total += 1
		total = 2
	}
	return
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_refused_refactoring(client, "Invert if", "'defer'", source)
	expect_refactoring(client, "Invert if and swap the branches", `
 package game
 
 count :: proc(ready: bool) -> (total: int) {
-	i<|>f ready {
+	if !ready {
+	} else {
 		defer total += 1
 		total = 2
 	}
 	return
 }
`)
}
