package stale_read

import "../../../src/arenas"
import "../../../src/syntax"
import "core:fmt"

main :: proc() {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	file := syntax.create(&pool, "/stale.odin", 0, "package stale\n")
	code := file.text
	syntax.release(file)
	syntax.release(syntax.create(&pool, "/next.odin", 0, "package next\n"))
	fmt.println(code)
}
