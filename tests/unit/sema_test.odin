package unit_tests

import "../../src/arenas"
import "../../src/syntax"
import "../../src/lsp"
import "../../src/request"
import "../../src/workspace"
import "core:mem/virtual"
import "core:testing"

@(test)
versions_of_one_file_never_share_an_identity :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	last: syntax.File_Id
	for _ in 0 ..< 100 {
		file := syntax.create(&pool, "main.odin", 1, "package game\n")
		testing.expect(t, file.id > last)
		last = file.id
		syntax.release(file)
	}
}

@(test)
locations_outlive_the_file_they_point_into :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	files: arenas.Pool
	arenas.init(&files, syntax.ARENA_LIMITS)
	defer arenas.destroy(&files)

	uri := workspace.uri_from_path("/game/main.odin")
	file := syntax.create(&files, "/game/main.odin", 1, "package game\n", uri)
	client: lsp.Client
	shared := request.Shared{client = &client}
	ctx := request.Context{shared = &shared}
	location := request.location_of(&ctx, file, 0, 7)
	syntax.release(file)
	reused := syntax.create(&files, "/another/path.odin", 1, "package other\n", "file:///another/path.odin")
	testing.expect_value(t, location.uri, uri)
	syntax.release(reused)
}
