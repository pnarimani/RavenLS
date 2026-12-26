package unit_tests

import "../../src/refactor"
import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
SCANNED_PROJECT :: `
=== main.odin
package game

first :: proc(value: int) {
	total := value
	total += value
}

second :: proc() {}
`

@(test)
a_declaration_is_scanned_once_while_the_cache_is_held :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(SCANNED_PROJECT)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	path := testkit.path_in(resolver.directory, "main.odin")

	file := snapshot.hold_file(&resolver.files, path)
	start := strings.index(file.text, "total")
	other := strings.index(file.text, "second")
	first, _ := refactor.scan(&resolver.session, file, start)
	again, _ := refactor.scan(&resolver.session, file, start + 20)
	testing.expect(t, first != nil && first == again)
	elsewhere, _ := refactor.scan(&resolver.session, file, other)
	testing.expect(t, elsewhere != nil && elsewhere != first)

	sema.trim(&resolver.session)
	file = snapshot.hold_file(&resolver.files, path)
	after, _ := refactor.scan(&resolver.session, file, start)
	testing.expect(t, after != nil && after != first)
}
