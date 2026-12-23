package integration_tests

import "../../src/arenas"
import "../../src/syntax"
import "core:mem/virtual"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:os"
import "core:testing"

@(private = "file")
SAMPLED_PACKAGES :: []string {
	"base/runtime",
	"base/intrinsics",
	"core/fmt",
	"core/simd",
	"core/net",
	"core/strconv",
	"core/encoding/json",
	"core/math/linalg",
	"core/sys/posix",
	"vendor/raylib",
	"vendor/box3d",
	"vendor/libc-shim",
}

@(private = "file")
is_written_in :: proc(file: ^syntax.File, ident: ^ast.Ident) -> bool {
	word: tokenizer.Tokenizer
	tokenizer.init(&word, file.text[ident.pos.offset:], file.path, nil)
	return tokenizer.scan(&word).text == ident.name
}

@(test)
every_identifier_in_real_packages_is_found_at_its_own_position :: proc(t: ^testing.T) {
	Check :: struct {
		t:     ^testing.T,
		file:  ^syntax.File,
		count: int,
	}

	listing: virtual.Arena
	defer virtual.arena_destroy(&listing)
	context.allocator = virtual.arena_allocator(&listing)

	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)

	count := 0
	for directory in SAMPLED_PACKAGES {
		path, _ := os.join_path({ODIN_ROOT, directory}, context.allocator)
		entries, error := os.read_all_directory_by_path(path, context.allocator)
		testing.expectf(t, error == nil, "could not read %s: %v", path, error)
		for entry in entries {
			if os.ext(entry.name) != ".odin" {
				continue
			}
			code, _ := os.read_entire_file(entry.fullpath, context.allocator)
			file := syntax.create(&pool, entry.fullpath, 0, string(code))
			defer syntax.release(file)

			check := Check{t, file, 0}
			visitor := ast.Visitor {
				visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
					check := (^Check)(visitor.data)
					if node == nil {
						return nil
					}
					if ident, is_ident := node.derived.(^ast.Ident); is_ident && is_written_in(check.file, ident) {
						check.count += 1
						found := syntax.ident_at(check.file, ident.pos.offset)
						testing.expectf(check.t, found == ident, "%s(%d:%d): %s was not found", ident.pos.file, ident.pos.line, ident.pos.column, ident.name)
						free_all(context.temp_allocator)
					}
					return visitor
				},
				data = &check,
			}
			for declaration in syntax.tree(file).decls {
				ast.walk(&visitor, declaration)
			}
			count += check.count
		}
	}
	testing.expectf(t, count > 100_000, "only %d identifiers were checked", count)
}
