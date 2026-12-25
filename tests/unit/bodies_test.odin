package unit_tests

import "../../src/arenas"
import "../../src/syntax"
import "../testkit"
import "core:mem"
import "core:odin/ast"
import "core:strings"
import "core:testing"

@(private = "file")
BODY_PROGRAM :: `package game

Entity :: struct { health: int }
sizes := [?]int{1, 2, 3}
heal :: proc(entity: ^Entity) {
	entity.health += <|>amount
	twice := proc(x: int) -> int { return x * 2 }
}
empty :: proc() {}
`

@(private = "file")
Lazy_File :: struct {
	pool:   arenas.Pool,
	file:   ^syntax.File,
	cursor: int,
}

@(private = "file")
open_lazy_file :: proc(lazy: ^Lazy_File) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers(BODY_PROGRAM, {})
	arenas.init(&lazy.pool, syntax.ARENA_LIMITS)
	lazy.file = syntax.create(&lazy.pool, "main.odin", 1, marked.text)
	lazy.cursor = marked.cursor.? or_else 0
	syntax.skip_bodies(lazy.file)
}

@(private = "file")
close_lazy_file :: proc(lazy: ^Lazy_File) {
	syntax.release(lazy.file)
	arenas.destroy(&lazy.pool)
}

@(private = "file")
value_named :: proc(file: ^syntax.File, name: string) -> ^ast.Expr {
	for declaration in syntax.tree(file).decls {
		values := declaration.derived.(^ast.Value_Decl) or_continue
		if values.names[0].derived.(^ast.Ident).name == name {
			return values.values[0]
		}
	}
	return nil
}

@(test)
bodies_are_only_parsed_when_somebody_asks :: proc(t: ^testing.T) {
	lazy: Lazy_File
	open_lazy_file(&lazy)
	defer close_lazy_file(&lazy)
	heal := value_named(lazy.file, "heal").derived.(^ast.Proc_Lit)
	testing.expect(t, syntax.is_body_skipped(lazy.file, heal))
	testing.expect_value(t, len(heal.body.derived.(^ast.Block_Stmt).stmts), 0)
	before := syntax.memory_of(lazy.file)

	memory: syntax.Body_Memory
	body := syntax.parse_body(lazy.file, heal, &memory, context.temp_allocator).derived.(^ast.Block_Stmt)
	testing.expect_value(t, len(body.stmts), 2)
	testing.expect_value(t, lazy.file.text[body.stmts[0].pos.offset:body.stmts[0].end.offset], "entity.health += amount")
	testing.expect_value(t, body.stmts[0].pos.line, 6)
	testing.expect_value(t, body.stmts[0].pos.column, 2)
	testing.expect_value(t, syntax.memory_of(lazy.file), before)

	empty := value_named(lazy.file, "empty").derived.(^ast.Proc_Lit)
	testing.expect(t, !syntax.is_body_skipped(lazy.file, empty))
	testing.expect(t, syntax.parse_body(lazy.file, empty, &memory, context.temp_allocator) == empty.body)
}

@(test)
a_file_without_bodies_still_knows_its_tables :: proc(t: ^testing.T) {
	lazy: Lazy_File
	open_lazy_file(&lazy)
	defer close_lazy_file(&lazy)
	testing.expect_value(t, len(value_named(lazy.file, "sizes").derived.(^ast.Comp_Lit).elems), 3)
}

@(test)
paths_lead_into_bodies_that_were_left_out :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lazy: Lazy_File
	open_lazy_file(&lazy)
	defer close_lazy_file(&lazy)
	ident := syntax.ident_at(lazy.file, lazy.cursor)
	testing.expect(t, ident != nil)
	testing.expect_value(t, ident.name, "amount")
}

@(test)
blocks_in_a_body_without_a_clear_end_are_kept :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	file := syntax.create(&pool, "main.odin", 1, "package game\nmain :: proc() { if ready { start() }; write(\"\"\"}\"\"\") }\n")
	defer syntax.release(file)
	syntax.skip_bodies(file)
	main := value_named(file, "main").derived.(^ast.Proc_Lit)
	testing.expect(t, !syntax.is_body_skipped(file, main))
	choice := main.body.derived.(^ast.Block_Stmt).stmts[0].derived.(^ast.If_Stmt)
	testing.expect_value(t, len(choice.body.derived.(^ast.Block_Stmt).stmts), 1)
}

when .Thread not_in ODIN_SANITIZER_FLAGS {
	@(test)
	bodies_are_left_out_before_parsing_or_not_at_all :: proc(t: ^testing.T) {
		lazy: Lazy_File
		open_lazy_file(&lazy)
		defer close_lazy_file(&lazy)
		_ = syntax.tree(lazy.file)
		testing.expect_assert(t, "the bodies can only be left out before the file is parsed")
		syntax.skip_bodies(lazy.file)
	}
}

@(test)
a_damaged_body_does_not_hide_the_declarations_after_it :: proc(t: ^testing.T) {
	damages := []string{
		"\tif ready {\n",
		"\tx := `\n",
		"\tx := \"\n",
		"\tcall(\n",
		"\t/*\n",
	}
	for damage in damages {
		code := strings.concatenate({"package game\n\nstart :: proc() {\n", damage, "}\n\nhealth :: 100\n\n@(private)\nstop :: proc() {\n\ty := `raw`\n\t/* note */\n}\n\nresume :: proc() {}\n}\n"}, context.temp_allocator)
		pool: arenas.Pool
		arenas.init(&pool, syntax.ARENA_LIMITS)
		defer arenas.destroy(&pool)
		whole := syntax.create(&pool, "main.odin", 1, code)
		defer syntax.release(whole)
		lazy := syntax.create(&pool, "main.odin", 1, code)
		defer syntax.release(lazy)
		syntax.skip_bodies(lazy)
		for name in ([]string{"health", "stop", "resume"}) {
			if value_named(whole, name) != nil {
				testing.expectf(t, value_named(lazy, name) != nil, "%q hides %s", damage, name)
			}
		}
	}
}

@(test)
parsing_a_body_never_frees_what_it_did_not_allocate :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	code := "package game\nmain :: proc() {\n\tfor item in items { use(item) }\n\t@(wrong) count += 1\n\tname, { x = 1 }\n}\n"
	file := syntax.create(&pool, "main.odin", 1, code)
	defer syntax.release(file)
	syntax.skip_bodies(file)
	main := value_named(file, "main").derived.(^ast.Proc_Lit)

	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, context.temp_allocator)
	defer mem.tracking_allocator_destroy(&tracker)
	tracker.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	memory: syntax.Body_Memory
	body := syntax.parse_body(file, main, &memory, mem.tracking_allocator(&tracker))
	testing.expect(t, len(body.derived.(^ast.Block_Stmt).stmts) > 0)
	testing.expect_value(t, len(tracker.bad_free_array), 0)
}

@(test)
a_small_file_does_not_keep_the_memory_of_a_large_one_before_it :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	line := "greeting :: proc() { hello() }\n"
	large := syntax.create(&pool, "large.odin", 0, strings.concatenate({"package words\n", strings.repeat(line, 50_000, context.temp_allocator)}, context.temp_allocator))
	syntax.release(large)
	small := syntax.create(&pool, "small.odin", 0, "package words\ngreeting :: proc() { hello() }\n")
	defer syntax.release(small)
	syntax.skip_bodies(small)
	syntax.tree(small)
	kept := int(small.arena.curr_block.committed)
	testing.expectf(t, kept <= 2 * syntax.memory_of(small), "a file of %d bytes keeps %d bytes", syntax.memory_of(small), kept)
}

@(test)
parsing_a_short_body_again_takes_little_memory :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	file := syntax.create(&pool, "main.odin", 1, "package game\nmain :: proc() {\n\tcount += 1\n}\n")
	defer syntax.release(file)
	syntax.skip_bodies(file)
	main := value_named(file, "main").derived.(^ast.Proc_Lit)

	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, context.temp_allocator)
	defer mem.tracking_allocator_destroy(&tracker)
	context.allocator = mem.tracking_allocator(&tracker)
	body := syntax.PARSE_AGAIN.find(syntax.PARSE_AGAIN.data, file, main)
	testing.expect(t, len(body.derived.(^ast.Block_Stmt).stmts) == 1)
	testing.expectf(t, tracker.total_memory_allocated < 4 << 10, "%d bytes allocated", tracker.total_memory_allocated)
}
