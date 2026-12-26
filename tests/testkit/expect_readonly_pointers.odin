package testkit

import "../../src/arenas"
import "../../src/index"
import "../../src/lsp"
import "../../src/pointer_parameters"
import "../../src/request"
import "../../src/snapshot"
import "../../src/usages"
import "core:mem/virtual"
import "core:slice"
import "core:testing"

expect_readonly_pointers :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	marked := parse_or_report(t, source, loc, {"warning"})
	if len(marked) == 0 {
		return
	}
	directory := create_directory(marked)
	defer remove_directory(directory)
	configure_odin_root(directory, ODIN_ROOT)
	indexes: arenas.Pool
	arenas.init(&indexes, index.ARENA_LIMITS)
	defer arenas.destroy(&indexes)
	resolver := open_resolver(directory)
	defer close_resolver(resolver)
	index_project(resolver, marked, &indexes)

	client: lsp.Client
	providers: request.Providers
	shared: request.Shared
	ctx: request.Context
	request.begin(&ctx, &shared, &client, snapshot.retain(resolver.view), &resolver.cache, &providers)
	defer request.end(&ctx)
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)

	actual := slice.clone(marked)
	for &file in actual {
		file.source.ranges = nil
		context.allocator = virtual.arena_allocator(&arena)
		search: usages.Search
		usages.begin(&search, &ctx)
		defer usages.end(&search)
		held := usages.file_at(&search, path_in(resolver.directory, file.path))
		if held == nil {
			continue
		}
		ranges := make([dynamic]Marked_Range)
		{
			for finding in pointer_parameters.find(&search, held) {
				append(&ranges, Marked_Range{"warning", finding.message, finding.start, finding.end})
			}
		}
		file.source.ranges = ranges[:]
	}
	for &file, i in actual {
		if !are_same_ranges(marked[i].source.ranges, file.source.ranges) {
			report(t, loc, "other warnings were found.\n--- expected\n%s\n--- actual\n%s", render_project(marked), render_project(actual))
			return
		}
	}
}

expect_no_readonly_pointers :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	expect_readonly_pointers(t, source, loc)
}
