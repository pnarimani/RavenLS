package integration_tests

import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
open_coroutines :: proc(t: ^testing.T, code: string) -> ^testkit.Client {
	return testkit.start_coroutine_server(t, strings.concatenate({code, testkit.COROUTINE_LIBRARY}, context.temp_allocator))
}

@(test)
memory_released_by_a_skipped_defer_moves_to_the_coroutine :: proc(t: ^testing.T) {
	client := open_coroutines(t, `
=== slices.odin
package game

import "co"

slices :: proc() {
	path := make([]int, 10)
	defer delete(path)

	co.wait(1)
	path[0] = 1
}
=== arrays.odin
package game

import coroutines "co"

arrays :: proc() {
	path := make([dynamic]int)
	defer delete(path)
	for i in 0 ..< 3 {
		append(&path, i)
		coroutines.yield()
	}
}
=== clones.odin
package game

import "co"
import "core:fmt"
import "core:strings"

clones :: proc(name: string) {
	shout := strings.to_upper(name)
	defer delete(shout)
	line := fmt.aprintf("%s!", shout)
	defer delete(line)
	co.wait(1)
}
=== given.odin
package game

import "co"

given :: proc() {
	path := make([]int, 10, context.allocator)
	defer delete(path)
	co.wait(1)
}
=== replaced.odin
package game

import "co"

replaced :: proc() {
	path := make([]int, 10)
	defer delete(path)
	co.wait(1)
	path = make([]int, 20)
}
=== repeated.odin
package game

import "co"

repeated :: proc() {
	for _ in 0 ..< 3 {
		path := make([]int, 10)
		defer delete(path)
		co.wait(1)
	}
}
`)
	defer testkit.disconnect(client)
	TITLE :: "Allocate 'path' with 'co.allocator()' instead"
	expect_quick_fix(client, TITLE, `
=== slices.odin
 package game
 
 import "co"
 
 slices :: proc() {
-	path := make([]int, 10)
-	def<|>er delete(path)
+	path := make([]int, 10, co.allocator())
 
 	co.wait(1)
 	path[0] = 1
 }
`)
	expect_quick_fix(client, "Allocate 'path' with 'coroutines.allocator()' instead", `
=== arrays.odin
 package game
 
 import coroutines "co"
 
 arrays :: proc() {
-	path := make([dynamic]int)
-	defer delete(pa<|>th)
+	path := make([dynamic]int, coroutines.allocator())
 	for i in 0 ..< 3 {
 		append(&path, i)
 		coroutines.yield()
 	}
 }
`)
	expect_quick_fix(client, "Allocate 'shout' with 'co.allocator()' instead", `
=== clones.odin
 package game
 
 import "co"
 import "core:fmt"
 import "core:strings"
 
 clones :: proc(name: string) {
-	shout := strings.to_upper(name)
-	<|>defer delete(shout)
+	shout := strings.to_upper(name, co.allocator())
 	line := fmt.aprintf("%s!", shout)
 	defer delete(line)
 	co.wait(1)
 }
`)
	testkit.close_document(client, "clones.odin")
	expect_quick_fix(client, "Allocate 'line' with 'co.allocator()' instead", `
=== clones.odin
 package game
 
 import "co"
 import "core:fmt"
 import "core:strings"
 
 clones :: proc(name: string) {
 	shout := strings.to_upper(name)
 	defer delete(shout)
-	line := fmt.aprintf("%s!", shout)
-	<|>defer delete(line)
+	line := fmt.aprintf("%s!", shout, allocator = co.allocator())
 	co.wait(1)
 }
`)
	expect_no_code_action(client, TITLE, `
=== given.odin
package game

import "co"

given :: proc() {
	path := make([]int, 10, context.allocator)
	<|>defer delete(path)
	co.wait(1)
}
`)
	expect_no_code_action(client, TITLE, `
=== replaced.odin
package game

import "co"

replaced :: proc() {
	path := make([]int, 10)
	<|>defer delete(path)
	co.wait(1)
	path = make([]int, 20)
}
`)
	expect_no_code_action(client, TITLE, `
=== repeated.odin
package game

import "co"

repeated :: proc() {
	for _ in 0 ..< 3 {
		path := make([]int, 10)
		<|>defer delete(path)
		co.wait(1)
	}
}
`)
}

@(test)
a_skipped_defer_becomes_a_cleanup_of_the_coroutine :: proc(t: ^testing.T) {
	client := open_coroutines(t, `
=== game.odin
package game

Door :: struct {
	is_open: bool,
}

Game :: struct {
	door: Door,
}

close :: proc(door: ^Door) {
	door.is_open = false
}

close_all :: proc() {}

close_loudly :: proc(door: ^Door, volume := 1) {}

try_close :: proc(door: ^Door) -> bool {
	return true
}
=== plain.odin
package game

import "co"

plain :: proc() {
	defer close_all()
	co.wait(1)
}
=== pointer.odin
package game

import "co"

pointer :: proc(door: ^Door) {
	defer close(door)
	co.wait(1)
}
=== field.odin
package game

import "co"

field :: proc(game: ^Game) {
	defer close(&game.door)
	co.wait(1)
}
=== local.odin
package game

import "co"

local :: proc() {
	door: Door
	defer close(&door)
	co.wait(1)
}
=== defaulted.odin
package game

import "co"

defaulted :: proc(door: ^Door) {
	defer close_loudly(door)
	co.wait(1)
}
=== result.odin
package game

import "co"

result :: proc(door: ^Door) {
	defer try_close(door)
	co.wait(1)
}
=== inner.odin
package game

import "co"

inner :: proc(door: ^Door) {
	if door.is_open {
		defer close(door)
		co.wait(1)
	}
}
=== changed.odin
package game

import "co"

changed :: proc(first, second: ^Door) {
	door := first
	defer close(door)
	co.wait(1)
	door = second
}
`)
	defer testkit.disconnect(client)
	TITLE :: "Use 'co.on_exit' to run this when the coroutine ends"
	expect_quick_fix(client, TITLE, `
=== plain.odin
 package game
 
 import "co"
 
 plain :: proc() {
-	def<|>er close_all()
+	co.on_exit(close_all)
 	co.wait(1)
 }
`)
	expect_quick_fix(client, TITLE, `
=== pointer.odin
 package game
 
 import "co"
 
 pointer :: proc(door: ^Door) {
-	def<|>er close(door)
+	co.on_exit(close, door)
 	co.wait(1)
 }
`)
	expect_quick_fix(client, TITLE, `
=== field.odin
 package game
 
 import "co"
 
 field :: proc(game: ^Game) {
-	def<|>er close(&game.door)
+	co.on_exit(close, &game.door)
 	co.wait(1)
 }
`)
	for refused in ([]string{`
=== local.odin
package game

import "co"

local :: proc() {
	door: Door
	def<|>er close(&door)
	co.wait(1)
}
`, `
=== defaulted.odin
package game

import "co"

defaulted :: proc(door: ^Door) {
	def<|>er close_loudly(door)
	co.wait(1)
}
`, `
=== result.odin
package game

import "co"

result :: proc(door: ^Door) {
	def<|>er try_close(door)
	co.wait(1)
}
`, `
=== inner.odin
package game

import "co"

inner :: proc(door: ^Door) {
	if door.is_open {
		def<|>er close(door)
		co.wait(1)
	}
}
`, `
=== changed.odin
package game

import "co"

changed :: proc(first, second: ^Door) {
	door := first
	def<|>er close(door)
	co.wait(1)
	door = second
}
`}) {
		expect_no_code_action(client, TITLE, refused)
	}
}

@(test)
temporary_memory_moves_to_the_coroutine :: proc(t: ^testing.T) {
	client := open_coroutines(t, `
=== talk.odin
package game

draw :: proc(text: string) {}
=== printed.odin
package game

import "co"
import "core:fmt"

printed :: proc(name: string) {
	text := fmt.tprintf("Hi %s", name)
	co.wait(1)
	draw(text)
}
=== allocated.odin
package game

import "co"
import "core:strings"

allocated :: proc(name: string) {
	text := strings.to_upper(name, context.temp_allocator)
	co.wait(1)
	draw(text)
}
=== given.odin
package game

import "co"
import "core:fmt"

say :: proc(text: string) {
	co.wait(1)
	draw(text)
}

given :: proc(name: string) {
	say(fmt.tprint(name, "!"))
}
=== endless.odin
package game

import "co"
import "core:fmt"

endless :: proc(name: string) {
	for {
		text := fmt.tprint(name)
		co.wait(1)
		draw(text)
	}
}
=== hidden.odin
package game

import "co"

hidden :: proc() {
	path := make([]int, 10, context.temp_allocator)
	co.wait(1)
	path[0] = 1
}
`)
	defer testkit.disconnect(client)
	TITLE :: "Allocate with 'co.allocator()' instead"
	expect_quick_fix(client, TITLE, `
=== printed.odin
 package game
 
 import "co"
 import "core:fmt"
 
 printed :: proc(name: string) {
-	text := fmt.tprintf("Hi %s", name)
+	text := fmt.aprintf("Hi %s", name, allocator = co.allocator())
 	co.wait(1)
 	draw(te<|>xt)
 }
`)
	expect_quick_fix(client, TITLE, `
=== allocated.odin
 package game
 
 import "co"
 import "core:strings"
 
 allocated :: proc(name: string) {
-	text := strings.to_upper(name, context.temp_allocator)
+	text := strings.to_upper(name, co.allocator())
 	co.wait(1)
 	draw(te<|>xt)
 }
`)
	expect_quick_fix(client, TITLE, `
=== given.odin
 package game
 
 import "co"
 import "core:fmt"
 
 say :: proc(text: string) {
 	co.wait(1)
 	draw(text)
 }
 
 given :: proc(name: string) {
-	say(fmt.tp<|>rint(name, "!"))
+	say(fmt.aprint(name, "!", allocator = co.allocator()))
 }
`)
	expect_refused_quick_fix(client, TITLE, "This memory is only freed when the coroutine ends, but the loop never ends", `
=== endless.odin
package game

import "co"
import "core:fmt"

endless :: proc(name: string) {
	for {
		text := fmt.tprint(name)
		co.wait(1)
		draw(te<|>xt)
	}
}
`)
}

@(test)
a_release_with_the_wrong_allocator_is_removed :: proc(t: ^testing.T) {
	client := open_coroutines(t, `
=== single.odin
package game

import "co"

single :: proc() {
	path := make([]int, 10, co.allocator())
	co.wait(1)
	delete(path)
}
=== deferred.odin
package game

import "co"

deferred :: proc() {
	path := new(int, co.allocator())
	defer free(path)
	co.wait(1)
}
=== block.odin
package game

import "co"

block :: proc() {
	path := new(int, co.allocator())
	defer {
		free(path)
	}
	co.wait(1)
}
=== used.odin
package game

import "co"

used :: proc() {
	path := new(int, co.allocator())
	co.wait(1)
	error := free(path)
	assert(error == nil)
}
`)
	defer testkit.disconnect(client)
	expect_quick_fix(client, "Remove 'delete'", `
=== single.odin
 package game
 
 import "co"
 
 single :: proc() {
 	path := make([]int, 10, co.allocator())
 	co.wait(1)
-	del<|>ete(path)
 }
`)
	expect_quick_fix(client, "Remove 'free'", `
=== deferred.odin
 package game
 
 import "co"
 
 deferred :: proc() {
 	path := new(int, co.allocator())
-	defer fr<|>ee(path)
 	co.wait(1)
 }
`)
	expect_quick_fix(client, "Remove 'free'", `
=== block.odin
 package game
 
 import "co"
 
 block :: proc() {
 	path := new(int, co.allocator())
-	defer {
-		fr<|>ee(path)
-	}
 	co.wait(1)
 }
`)
	expect_no_code_action(client, "Remove 'free'", `
=== used.odin
package game

import "co"

used :: proc() {
	path := new(int, co.allocator())
	co.wait(1)
	error := fr<|>ee(path)
	assert(error == nil)
}
`)
}

@(test)
a_hidden_library_is_not_used_by_a_fix :: proc(t: ^testing.T) {
	client := open_coroutines(t, `
=== shadowed.odin
package game

import "co"

pause :: proc() {
	co.wait(1)
}

shadowed :: proc(co: int) {
	path := make([]int, co)
	defer delete(path)
	pause()
}
=== without.odin
package game

without :: proc() {
	path := make([]int, 2)
	defer delete(path)
	pause()
}
`)
	defer testkit.disconnect(client)
	TITLE :: "Allocate 'path' with 'co.allocator()' instead"
	expect_refused_quick_fix(client, TITLE, "would mean something else", `
=== shadowed.odin
package game

import "co"

pause :: proc() {
	co.wait(1)
}

shadowed :: proc(co: int) {
	path := make([]int, co)
	def<|>er delete(path)
	pause()
}
`)
	expect_quick_fix(client, TITLE, `
=== without.odin
 package game
 
+import "co"
+
 without :: proc() {
-	path := make([]int, 2)
-	def<|>er delete(path)
+	path := make([]int, 2, co.allocator())
 	pause()
 }
`)
}

@(test)
fixes_for_coroutines_also_come_at_once_and_beside_broken_code :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project, _ := testkit.parse_project(strings.concatenate({`
=== main.odin
package game

import "co"

close :: proc() {}

run :: proc() {
	defer close()
	co.wait(1)
}

typing :: proc() {
	defer close()
	co.wait(
}
`, testkit.COROUTINE_LIBRARY}))
	options := testkit.with_index(testkit.default_options(), testkit.WARNING_PROBE)
	options.eager_code_actions = true
	options.odin_root = ODIN_ROOT
	client := testkit.start_in_process_server(t, project, options)
	client.probes_warnings = true
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	TITLE :: "Use 'co.on_exit' to run this when the coroutine ends"
	expect_quick_fix(client, TITLE, `
=== main.odin
 package game
 
 import "co"
 
 close :: proc() {}
 
 run :: proc() {
-	def<|>er close()
+	co.on_exit(close)
 	co.wait(1)
 }
 
 typing :: proc() {
 	defer close()
 	co.wait(
 }
`)
	expect_no_code_action(client, TITLE, `
=== main.odin
package game

import "co"

close :: proc() {}

run :: proc() {
	defer close()
	co.wait(1)
}

typing :: proc() {
	def<|>er close()
	co.wait(
}
`)
}

@(test)
no_fixes_for_coroutines_if_the_warnings_are_off :: proc(t: ^testing.T) {
	client := testkit.start_coroutine_server(t, strings.concatenate({`
=== main.odin
package game

import "co"

close :: proc() {}

run :: proc() {
	defer close()
	co.wait(1)
}
`, testkit.COROUTINE_LIBRARY}, context.temp_allocator), settings = `"warn_about_coroutines": false`)
	defer testkit.disconnect(client)
	expect_no_code_action(client, "Use 'co.on_exit' to run this when the coroutine ends", `
=== main.odin
package game

import "co"

close :: proc() {}

run :: proc() {
	def<|>er close()
	co.wait(1)
}
`)
}

@(test)
a_coroutine_fix_is_only_looked_for_where_the_editor_shows_a_warning :: proc(t: ^testing.T) {
	CODE :: `
=== main.odin
package game

import "co"

close :: proc() {}

run :: proc() {
	def<|>er close()
	co.wait(1)
}
`
	client := start_indexed_server(t, strings.concatenate({CODE, testkit.COROUTINE_LIBRARY}, context.temp_allocator), odin_root = ODIN_ROOT)
	defer testkit.disconnect(client)
	expect_no_code_action(client, "Use 'co.on_exit' to run this when the coroutine ends", CODE)
}
