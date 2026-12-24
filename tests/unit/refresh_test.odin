package unit_tests

import "../../src/services/refresh"
import "../testkit"
import "core:fmt"
import "core:testing"
import "core:time"

@(private = "file")
open_refreshed :: proc(t: ^testing.T, source: string) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	options := testkit.default_options()
	options.services = {refresh.SERVICE}
	options.wants_refreshes = true
	client := testkit.start_in_process_server(t, files, options)
	testkit.open_document(client, "other.odin", files[1].source.text)
	return client
}

@(test)
a_changed_declaration_asks_the_editor_to_refresh :: proc(t: ^testing.T) {
	client := open_refreshed(t, `=== main.odin
package main

main :: proc() {
	_ = helper()
}
=== other.odin
package main

helper :: proc() -> int {
	return 1
}
`)
	defer testkit.disconnect(client)
	expect_no_refresh(client)
	testkit.type_in_editor(client, `=== other.odin
 package main
 
 helper :: proc() -> int {
-	return 1
+	return 2
 }
`)
	expect_no_refresh(client)
	testkit.type_in_editor(client, `=== other.odin
 package main
 
-helper :: proc() -> int {
+helper :: proc() -> i32 {
 	return 2
 }
`)
	expect_refresh(client)
}

@(test)
a_file_changed_on_disk_asks_the_editor_to_refresh :: proc(t: ^testing.T) {
	client := open_refreshed(t, `=== main.odin
package main
=== other.odin
package main
=== third.odin
package main

LIMIT :: 1
`)
	defer testkit.disconnect(client)
	testkit.change_on_disk(client, "third.odin", "package main\n\nLIMIT :: 2\n")
	expect_refresh(client)
}

@(test)
typing_without_a_pause_does_not_put_the_refresh_off_forever :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_refreshed(t, `=== main.odin
package main
=== other.odin
package main
`)
	defer testkit.disconnect(client)
	refreshed := false
	for i in 0 ..< 30 {
		testkit.change_document(client, "other.odin", fmt.tprintf("package main\n\nLIMIT_%d :: 1\n", i))
		_, asked := testkit.wait_for_call(client, .Request, "workspace/inlayHint/refresh", 150 * time.Millisecond)
		if refreshed = asked; refreshed {
			break
		}
	}
	testing.expect(t, refreshed, "no refresh came while the declarations kept changing")
}

@(test)
a_comment_between_declarations_asks_for_no_refresh :: proc(t: ^testing.T) {
	client := open_refreshed(t, `=== main.odin
package main
=== other.odin
package main

LIMIT :: 1

helper :: proc() {}
`)
	defer testkit.disconnect(client)
	testkit.type_in_editor(client, `=== other.odin
 package main
 
 LIMIT :: 1
 
+// about helper
 helper :: proc() {}
`)
	expect_no_refresh(client)
}
