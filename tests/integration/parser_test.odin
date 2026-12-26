package integration_tests

import "../../src/arenas"
import "../../src/syntax"
import "../../src/tasks"
import "../../src/workspace"
import "../testkit"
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
fingerprint_of :: proc(file: ^ast.File, lazy: ^syntax.File = nil) -> (fingerprint: Fingerprint) {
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
		if lazy != nil {
			syntax.walk_with_bodies(&visitor, lazy, declaration, syntax.PARSE_AGAIN)
		} else {
			ast.walk(&visitor, declaration)
		}
	}
	if lazy != nil {
		return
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

@(private = "file")
compare_bodies :: proc(data: rawptr) {
	comparison := (^Comparison)(data)
	code, _ := os.read_entire_file(comparison.path, context.temp_allocator)
	whole := syntax.create(comparison.pool, comparison.path, 0, string(code))
	defer syntax.release(whole)
	lazy := syntax.create(comparison.pool, comparison.path, 0, string(code))
	defer syntax.release(lazy)
	syntax.skip_bodies(lazy)
	context.allocator = virtual.arena_allocator(lazy.arena)
	expected, found := fingerprint_of(syntax.tree(whole)), fingerprint_of(syntax.tree(lazy), lazy)
	comparison.same = expected.hash == found.hash
	comparison.nodes = found.nodes
}

@(private = "file")
DOCUMENTS_BUILTINS :: "/base/builtin/builtin.odin"

@(private = "file")
compare_every_library :: proc(t: ^testing.T, compare: proc(data: rawptr), except := "", loc := #caller_location) {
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
				if except == "" || !strings.has_suffix(testkit.slashed(path, context.temp_allocator), except) {
					append(&comparisons, Comparison{pool = &pool, path = path})
				}
			}
		}
	}
	workers: tasks.Pool
	tasks.start(&workers, 8)
	for &comparison in comparisons {
		tasks.submit(&workers, .Interactive, compare, &comparison)
	}
	tasks.stop(&workers)

	nodes := 0
	for comparison in comparisons {
		testing.expectf(t, comparison.same, "%s is parsed differently", comparison.path, loc = loc)
		nodes += comparison.nodes
	}
	testing.expectf(t, nodes > 5_000_000, "only %d nodes were compared", nodes, loc = loc)
}

@(test)
our_parser_agrees_with_the_core_parser_on_every_library :: proc(t: ^testing.T) {
	compare_every_library(t, compare_parsers, DOCUMENTS_BUILTINS)
}

@(test)
bodies_parsed_later_are_the_same_in_every_library :: proc(t: ^testing.T) {
	compare_every_library(t, compare_bodies)
}

@(test)
nesting_that_the_compiler_accepts_is_not_too_deep_for_us :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Shape :: struct {
		before, open, middle, close, after: string,
		count:                              int,
	}
	shapes := []Shape{
		{"x := ", "(", "1", ")", "", 98},
		{"f :: proc \"contextless\" (i: int) -> int { return i }\nx := ", "f(", "1", ")", "", 98},
		{"a: [4]int\nx := ", "a[", "1", "]", "", 98},
		{"T :: [1]any\nx := ", "T{", "1", "}", "", 49},
		{"x: ", "[1]", "int", "", "", 98},
		{"x: ", "^", "int", "", "", 98},
		{"x := ", "!", "true", "", "", 98},
		{"x := ", "int(", "1", ")", "", 98},
		{"x := ", "proc() { x := ", "1", "; _ = x }", "", 32},
		{"x: ", "proc(a: ", "int", ")", "", 98},
		{"x :: ", "struct { a: ", "int", "}", "", 98},
		{"x := 1", " + 1", "", "", "", 98},
		{"x := 1", " if true else 1", "", "", "", 98},
		{"", "when true { ", "", "}", "", 50},
		{"m :: proc() { ", "if true { ", "", "}", "}", 48},
		{"m :: proc() { if true {}", " else if true {}", "", "", "}", 95},
		{"m :: proc() { ", "for { ", "", "}", "}", 48},
		{"m :: proc() { ", "{ ", "", "}", "}", 97},
	}
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	for shape in shapes {
		code := strings.concatenate({"package nested\n\n", shape.before, strings.repeat(shape.open, shape.count), shape.middle, strings.repeat(shape.close, shape.count), shape.after, "\n"})
		files := []testkit.Project_File{{path = "main.odin", source = {text = code}}}
		directory := testkit.create_directory(files)
		defer testkit.remove_directory(directory)
		errors, succeeded := testkit.run({"odin", "check", directory, "-no-entry-point"})
		testing.expectf(t, succeeded, "the compiler refuses %d times %q: %s", shape.count, shape.open, errors)

		file := syntax.create(&pool, "main.odin", 0, code)
		defer syntax.release(file)
		testing.expectf(t, len(syntax.errors(file)) == 0, "%d times %q: %v", shape.count, shape.open, syntax.errors(file))
	}
}

@(private = "file")
ACCEPTED_SINCE_2026_12A := []string {
	`f :: proc(s: []int, n: int) {
	#unroll for i in 0 ..< 3 {}
}`,
	`f :: proc(s: []int, n: int) {
	#unroll for i, k in 0 ..< 3 do _ = i + k
}`,
	`f :: proc(s: []int, n: int) {
	#unroll(4) for &v, i, lane in s {
		v = i + lane
	}
}`,
	`f :: proc(s: []int, n: int) {
	#unroll(4, tail = .Unrolled) for v in s {}
}`,
	`f :: proc(s: []int, n: int) {
	outer: #unroll(4) for v in s {
		break outer
	}
}`,
	`f :: proc(s: []int, n: int) {
	#unroll(1) for i := 0; i < n; i += 1 {}
}`,
	`f :: proc(s: []int, n: int) {
	#unroll(1) for i < n {}
}`,
	`f :: proc(s: []int, n: int) {
	#no_bounds_check s[0] = 1
	#type_assert {}
	#bounds_check return
}`,
	`f :: proc(s: []int, n: int) {
	#force_inline f(s, n)
	#force_no_inline f(s, n)
}`,
	`f :: proc(s: []int, n: int) {
	x := 1 \
		if true else 2
}`,
	`f :: proc(s: []int, n: int) {
	x := 1 \
		when true else 2
}`,
	`f :: proc(s: []int, n: int) {
	ok := !
		true
}`,
	`P :: proc() -> !
when true {}`,
	`x := '\ud800'
y := "\udfff"`,
	`a := 1e_1
b := 1.5e+1_0
c := 0e1
d := 0.5
e := 012`,
	`P :: proc() #type_assert {}
Q :: proc() #no_type_assert #optional_ok {}`,
	`x: #row_major matrix[2, 2]f32`,
	`f :: proc(location := #branch_location) {}`,
	`S :: struct {
	a: int
}
f :: proc(
	a: int
) -> (b: int,
	c: int
) {}`,
}

@(private = "file")
REFUSED_SINCE_2026_12A := []string {
	`f()`,
	`x = 1`,
	`1 + 2`,
	`if true {}`,
	`return`,
	`when true {
	import "core:fmt"
}`,
	`using import "core:fmt"`,
	`f :: proc() do return`,
	`T :: proc() #optional_ok`,
	`f :: proc(a, b,: int) {}`,
	`f :: proc() #unknown {}`,
	`f :: proc() #bounds_check #bounds_check {}`,
	`f :: proc() #require_results {}`,
	`f :: proc() #type_assert #no_type_assert {}`,
	`#define X 1`,
	`x := #what 1`,
	`x := 0b12`,
	`x := 0x`,
	`x := 1e`,
	`x := '\U00110000'`,
	`x: type_of(*)`,
	`f :: proc(s: []int, n: int) {
	#unroll for i := 0; i < n; i += 1 {}
}`,
	`f :: proc(s: []int, n: int) {
	#no_bounds_check break
}`,
	`f :: proc(s: []int, n: int) {
	#bounds_check #no_bounds_check {}
}`,
	`f :: proc(s: []int, n: int) {
	#type_assert X :: 1
}`,
	`f :: proc(s: []int, n: int) {
	x: #relative(u16) ^int
}`,
	`f :: proc(s: []int, n: int) {
	#unroll() for v in s {}
}`,
}

@(private = "file")
both_parsers :: proc(pool: ^arenas.Pool, snippet: string) -> (ours, theirs: Fingerprint, our_errors, their_errors: int) {
	code := strings.concatenate({"package snippets", "\n\n", snippet, "\n"}, context.temp_allocator)
	file := syntax.create(pool, "snippet.odin", 0, code)
	defer syntax.release(file)
	ours = fingerprint_of(syntax.tree(file))
	our_errors = len(syntax.errors(file))

	context.allocator = virtual.arena_allocator(file.arena)
	original := ast.File {
		fullpath = file.path,
		src      = file.text,
	}
	state := parser.default_parser()
	state.err = nil
	state.warn = nil
	parser.parse_file(&state, &original)
	theirs = fingerprint_of(&original)
	their_errors = state.error_count
	return
}

@(test)
both_parsers_read_the_syntax_of_the_latest_release_alike :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	for snippet in ACCEPTED_SINCE_2026_12A {
		ours, theirs, our_errors, their_errors := both_parsers(&pool, snippet)
		testing.expectf(t, our_errors == 0 && their_errors == 0, "%q: we report %d errors and the core parser %d", snippet, our_errors, their_errors)
		testing.expectf(t, ours == theirs, "%q is parsed differently", snippet)
	}
}

@(test)
both_parsers_refuse_what_the_latest_release_refuses :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	for snippet in REFUSED_SINCE_2026_12A {
		_, _, our_errors, their_errors := both_parsers(&pool, snippet)
		testing.expectf(t, our_errors > 0, "%q: we report nothing, the core parser %d errors", snippet, their_errors)
	}
}
