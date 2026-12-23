package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/sema"
import "../../src/syntax"
import "../../src/lsp"
import "../../src/request"
import "../../src/workspace"
import "core:mem/virtual"
import "core:slice"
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
sessions_share_scopes_and_keep_what_they_use :: proc(t: ^testing.T) {
	files: arenas.Pool
	arenas.init(&files, syntax.ARENA_LIMITS)
	defer arenas.destroy(&files)
	cache: sema.Cache
	sema.init_cache(&cache, capacity = 1)
	token: cancellation.Token

	old := syntax.create(&files, "main.odin", 1, "package game\n\nheal :: proc() {}\n")
	new_version := syntax.create(&files, "main.odin", 2, "package game\n\nrestore :: proc() {}\n")
	first := sema.begin(nil, &cache, &token)
	second := sema.begin(nil, &cache, &token)

	scope := sema.file_scope(&first, old)
	testing.expect_value(t, sema.file_scope(&second, old), scope)
	changed := sema.file_scope(&first, new_version)
	testing.expect(t, "restore" in changed.declarations && "heal" not_in changed.declarations)
	testing.expect(t, "heal" in scope.declarations)
	testing.expect_value(t, len(cache.scopes), 1)

	sema.end(&first)
	testing.expect(t, "heal" in scope.declarations)
	testing.expect_value(t, arenas.live_count(&cache.pool), 2)
	sema.end(&second)
	testing.expect_value(t, arenas.live_count(&cache.pool), 1)
	sema.destroy_cache(&cache)
	syntax.release(old)
	syntax.release(new_version)
}

@(test)
declarations_inside_foreign_and_when_blocks_belong_to_the_file :: proc(t: ^testing.T) {
	files: arenas.Pool
	arenas.init(&files, syntax.ARENA_LIMITS)
	defer arenas.destroy(&files)
	file := syntax.create(&files, "main.odin", 1, `package game
foreign library { InitWindow :: proc() --- }
when ODIN_DEBUG { verbose :: true } else when ODIN_TEST { testing :: true } else { quiet :: true }
main :: proc() { local := 1 }
`)
	defer syntax.release(file)
	cache: sema.Cache
	sema.init_cache(&cache)
	defer sema.destroy_cache(&cache)
	token: cancellation.Token
	session := sema.begin(nil, &cache, &token)
	defer sema.end(&session)

	names := make([dynamic]string, context.temp_allocator)
	for name in sema.file_scope(&session, file).declarations {
		append(&names, name)
	}
	slice.sort(names[:])
	testing.expectf(t, slice.equal(names[:], []string{"InitWindow", "main", "quiet", "testing", "verbose"}), "got %q", names)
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
	ctx := request.Context{client = &client}
	location := request.location_of(&ctx, file, 0, 7)
	syntax.release(file)
	reused := syntax.create(&files, "/another/path.odin", 1, "package other\n", "file:///another/path.odin")
	testing.expect_value(t, location.uri, uri)
	syntax.release(reused)
}
