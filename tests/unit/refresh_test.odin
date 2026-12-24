package unit_tests

import "../../src/services/refresh"
import "../testkit"
import "core:testing"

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
