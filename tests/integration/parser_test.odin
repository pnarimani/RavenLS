package integration_tests

import "../../src/arenas"
import "../../src/syntax"
import "../../src/tasks"
import "../../src/workspace"
import "core:hash"
import "core:mem/virtual"
import "core:odin/ast"
import "core:odin/parser"
import "core:os"
import "core:reflect"
import "core:strings"
import "core:testing"

@(private = "file")
Comparison :: struct {
	pool:  ^arenas.Pool,
	path:  string,
	same:  bool,
	nodes: int,
}

@(private = "file")
Fingerprint :: struct {
	hash:  u64,
	nodes: int,
}

@(private = "file")
fingerprint_of :: proc(file: ^ast.File) -> (fingerprint: Fingerprint) {
	visitor := ast.Visitor {
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			fingerprint := (^Fingerprint)(visitor.data)
			facts: [4]int
			if node != nil {
				facts = {int(reflect.get_union_variant_raw_tag(node.derived)), node.pos.offset, node.end.offset, node.end.line} + 1
				fingerprint.nodes += 1
			}
			fingerprint.hash = hash.fnv64a((cast([^]byte)&facts)[:size_of(facts)], fingerprint.hash)
			return visitor if node != nil else nil
		},
		data  = &fingerprint,
	}
	for declaration in file.decls {
		ast.walk(&visitor, declaration)
	}
	fingerprint.nodes += len(file.comments) + len(file.imports) + len(file.tags)
	return
}

@(private = "file")
compare_parsers :: proc(data: rawptr) {
	comparison := (^Comparison)(data)
	code, _ := os.read_entire_file(comparison.path, context.temp_allocator)
	file := syntax.create(comparison.pool, comparison.path, 0, string(code))
	defer syntax.release(file)
	ours := fingerprint_of(syntax.tree(file))

	context.allocator = virtual.arena_allocator(file.arena)
	original := ast.File {
		fullpath = file.path,
		src      = file.text,
	}
	state := parser.default_parser()
	state.err = nil
	state.warn = nil
	parser.parse_file(&state, &original)
	theirs := fingerprint_of(&original)
	comparison.same = ours == theirs && len(syntax.errors(file)) == state.error_count
	comparison.nodes = ours.nodes
}

@(test)
our_parser_agrees_with_the_core_parser_on_every_library :: proc(t: ^testing.T) {
	listing: virtual.Arena
	defer virtual.arena_destroy(&listing)
	context.allocator = virtual.arena_allocator(&listing)

	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)

	comparisons := make([dynamic]Comparison)
	for collection in ([]string{"base", "core", "vendor", "examples"}) {
		for found in workspace.list_packages(strings.concatenate({ODIN_ROOT, "/", collection})) {
			for path in workspace.list_package_files(found.directory, workspace.host_target()) {
				append(&comparisons, Comparison{pool = &pool, path = path})
			}
		}
	}
	workers: tasks.Pool
	tasks.start(&workers, 8)
	for &comparison in comparisons {
		tasks.submit(&workers, .Interactive, compare_parsers, &comparison)
	}
	tasks.stop(&workers)

	nodes := 0
	for comparison in comparisons {
		testing.expectf(t, comparison.same, "%s is parsed differently", comparison.path)
		nodes += comparison.nodes
	}
	testing.expectf(t, nodes > 5_000_000, "only %d nodes were compared", nodes)
}
