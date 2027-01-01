package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:testing"

@(private = "file")
PROJECT :: `
=== main.odin
package game

LIMIT :: 1
`

@(private = "file")
read_as :: proc(resolver: ^testkit.Resolver, configuration: int) {
	view := snapshot.reconfigured(resolver.view, configuration)
	defer snapshot.release(view)
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	session := sema.begin(&files, &resolver.cache, &resolver.token)
	defer sema.end(&session)
	sema.package_in(&session, resolver.directory)
}

@(test)
reading_another_configuration_does_not_push_out_the_active_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(PROJECT)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.write_file(directory, "ravenls.json5", testkit.odin_root_config(ODIN_ROOT, `"profiles": {"server": {"target": "freebsd_amd64"}, "web": {"target": "js_wasm32"}}`))
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)

	for max_idle in ([]int{1, 2}) {
		sema.limit_cache(&resolver.cache, sema.PROGRAM_BUDGET, sema.TABLE_BUDGET, max_idle)
		sema.package_in(&resolver.session, resolver.directory)
		testkit.end_resolving(resolver)
		read_as(resolver, 1)
		read_as(resolver, 2)
		testkit.begin_resolving(resolver)
		testing.expectf(t, sema.is_loaded(&resolver.session, resolver.directory), "with room for %d the active program was dropped", max_idle)
	}
}
