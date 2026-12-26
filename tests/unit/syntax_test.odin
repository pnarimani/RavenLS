package unit_tests

import "../../src/arenas"
import "../../src/syntax"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:mem/virtual"
import "core:odin/ast"
import "core:reflect"
import "core:strings"
import "core:testing"
import "core:thread"

@(private = "file")
Parsed :: struct {
	pool:   arenas.Pool,
	file:   ^syntax.File,
	marked: testkit.Marked_Source,
}

@(private = "file")
parse_marked :: proc(t: ^testing.T, parsed: ^Parsed, source: string) {
	problem: string
	parsed.marked, problem = testkit.parse_markers(source, {"ident", "error"})
	testing.expect_value(t, problem, "")
	arenas.init(&parsed.pool, syntax.ARENA_LIMITS)
	parsed.file = syntax.create(&parsed.pool, "main.odin", 1, parsed.marked.text)
}

@(private = "file")
destroy_parsed :: proc(t: ^testing.T, parsed: ^Parsed) {
	syntax.release(parsed.file)
	testing.expect_value(t, arenas.live_count(&parsed.pool), 0)
	arenas.destroy(&parsed.pool)
}

@(private = "file")
expect_path :: proc(t: ^testing.T, source: string, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	parsed: Parsed
	parse_marked(t, &parsed, source)
	defer destroy_parsed(t, &parsed)

	names := make([dynamic]string)
	for node in syntax.path_at(parsed.file, parsed.marked.cursor.?) {
		append(&names, describe_node(node))
	}
	testing.expect_value(t, strings.join(names[:], " > "), expected, loc = loc)
}

@(private = "file")
describe_node :: proc(node: ^ast.Node) -> string {
	if ident, is_ident := node.derived.(^ast.Ident); is_ident {
		return ident.name
	}
	kind := fmt.tprint(reflect.union_variant_typeid(node.derived))
	return strings.trim_prefix(kind, "^")
}

@(private = "file")
expect_ident :: proc(t: ^testing.T, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	parsed: Parsed
	parse_marked(t, &parsed, source)
	defer destroy_parsed(t, &parsed)

	cursor := parsed.marked.cursor.?
	expected := parsed.marked.ranges[0]
	ident := syntax.ident_at(parsed.file, cursor)
	if testing.expect(t, ident != nil, "found no identifier", loc = loc) {
		testing.expect_value(t, ident.pos.offset, expected.start, loc = loc)
		testing.expect_value(t, ident.end.offset, expected.end, loc = loc)
	}
}

@(test)
a_file_exposes_its_declarations :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	parsed: Parsed
	parse_marked(t, &parsed, "package game\n\nimport \"core:fmt\"\n\nscore := 1\n\nmain :: proc() {}\n")
	defer destroy_parsed(t, &parsed)

	tree := syntax.tree(parsed.file)
	testing.expect_value(t, tree.pkg_name, "game")
	testing.expect_value(t, len(tree.imports), 1)
	testing.expect_value(t, len(tree.decls), 3)
	testing.expect_value(t, len(syntax.errors(parsed.file)), 0)
}

@(test)
syntax_errors_carry_their_place_and_message :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	parsed: Parsed
	parse_marked(t, &parsed, "package game\n\nscore := <error|)|>\n")
	defer destroy_parsed(t, &parsed)

	errors := syntax.errors(parsed.file)
	if testing.expect(t, len(errors) > 0) {
		testing.expect_value(t, errors[0].offset, parsed.marked.ranges[0].start)
		testing.expect(t, errors[0].message != "")
	}
}

@(test)
half_typed_code_keeps_its_other_declarations :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	bodies := []string{"player.", "heal(1,", "if player.", "x := Foo{a = ", "for i in "}
	for body in bodies {
		parsed: Parsed
		parse_marked(t, &parsed, fmt.tprintf("package game\n\nbefore :: 1\n\nmain :: proc() {{\n\t%s\n}}\n\nafter :: 2\n", body))
		defer destroy_parsed(t, &parsed)
		testing.expectf(t, len(syntax.tree(parsed.file).decls) >= 2, "%q lost its neighbours", body)
	}
}

@(test)
empty_and_headerless_files_have_an_empty_tree :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for source in ([]string{"", "\n", "// only a comment", "score := 1", "package"}) {
		parsed: Parsed
		parse_marked(t, &parsed, source)
		defer destroy_parsed(t, &parsed)
		testing.expect_value(t, len(syntax.tree(parsed.file).decls), 0)
		testing.expect_value(t, len(syntax.path_at(parsed.file, 0, context.temp_allocator)), 0)
	}
}

@(test)
the_path_leads_from_the_declaration_to_the_innermost_node :: proc(t: ^testing.T) {
	expect_path(
		t,
		`package game

main :: proc() {
	player.hea<|>lth += 1
}
`,
		"Value_Decl > Proc_Lit > Block_Stmt > Assign_Stmt > Selector_Expr > health",
	)
}

@(test)
identifiers_are_found_inside_and_at_both_ends :: proc(t: ^testing.T) {
	expect_ident(t, "package game\nmain :: proc() { <ident|<|>heal|>(player) }\n")
	expect_ident(t, "package game\nmain :: proc() { <ident|he<|>al|>(player) }\n")
	expect_ident(t, "package game\nmain :: proc() { <ident|heal<|>|>(player) }\n")
	expect_ident(t, "package game\nmain :: proc() { x := a*<ident|<|>b|> }\n")
	expect_ident(t, "package game\nmain :: proc() { x := <ident|a<|>|>*b }\n")
}

@(test)
identifiers_are_found_in_every_part_of_a_declaration :: proc(t: ^testing.T) {
	expect_ident(t, "package game\n@(<ident|pri<|>vate|>)\nscore: int\n")
	expect_ident(t, "package game\n@<ident|buil<|>tin|>\n@(private)\nscore: int\n")
	expect_ident(t, "package game\nTransform :: #row_major matrix[4, 4]<ident|f<|>32|>\n")
	expect_ident(t, "package game\n@(private=<ident|pri<|>vate|>, test)\nmain :: proc() {}\n")
	expect_ident(t, "package game\nPlayer :: struct { using entity: ^<ident|En<|>tity|>, }\n")
	expect_ident(t, "package game\nPlayer :: struct { <ident|na<|>me|>: string }\n")
	expect_ident(t, "package game\nheal :: proc(player: ^$T/<ident|En<|>tity|>) -> (ok: bool) where size_of(T) > 1 { return }\n")
	expect_ident(t, "package game\nheal :: proc(player: ^$T/Entity) -> (ok: bool) where <ident|si<|>ze_of|>(T) > 1 { return }\n")
	expect_ident(t, "package game\nflags: bit_set[<ident|Fl<|>ag|>; u8]\n")
	expect_ident(t, "package game\nforeign <ident|li<|>bc|> { puts :: proc(s: cstring) --- }\n")
	expect_ident(t, "package game\nforeign libc { puts :: proc(s: <ident|cs<|>tring|>) --- }\n")
	expect_ident(t, "package game\nmain :: proc() { <ident|ou<|>ter|>: for { break outer } }\n")
	expect_ident(t, "package game\nmain :: proc() { x := #simd[<ident|WI<|>DTH|>]f32{} }\n")
	expect_ident(t, "package game\nwhen <ident|ODIN<|>_DEBUG|> { x :: 1 }\n")
}

@(test)
names_win_over_the_missing_code_behind_them :: proc(t: ^testing.T) {
	expect_ident(t, "package game\nmain :: proc() { player.<ident|health<|>|>. }\n")
	expect_ident(t, "package game\nmain :: proc() { <ident|player<|>|>. }\n")
	expect_ident(t, "package game\nmain :: proc() {\n\tif player.<ident|health<|>|>\n}\n")
	expect_ident(t, "package game\nmain :: proc() {\n\tfor <ident|running<|>|>\n}\n")
}

@(test)
comments_do_not_change_what_a_file_declares :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	plain := syntax.create(&pool, "plain.odin", 1, "package game\nLIMIT :: 1\nrun :: proc() {}\n")
	defer syntax.release(plain)
	commented := syntax.create(&pool, "commented.odin", 1, "package game\n// the limit\nLIMIT :: 1 /* one */\nrun :: proc() {}\n")
	defer syntax.release(commented)
	for of in syntax.Fingerprint_Of {
		testing.expect_value(t, syntax.fingerprint_of(commented, of), syntax.fingerprint_of(plain, of))
	}
}

@(test)
a_file_stays_readable_until_its_last_holder_releases_it :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)

	file := syntax.create(&pool, "main.odin", 1, "package game\nscore := 1\n")
	reader := syntax.retain(file)
	syntax.release(file)
	testing.expect_value(t, arenas.live_count(&pool), 1)
	testing.expect_value(t, len(syntax.tree(reader).decls), 1)
	syntax.release(reader)
	testing.expect_value(t, arenas.live_count(&pool), 0)
}

@(test)
threads_that_ask_together_share_one_tree :: proc(t: ^testing.T) {
	Reader :: struct {
		file: ^syntax.File,
		tree: ^ast.File,
	}
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	file := syntax.create(&pool, "main.odin", 1, "package game\nscore := 1\n")
	defer syntax.release(file)

	readers: [8]Reader
	threads: [8]^thread.Thread
	for &reader, i in readers {
		reader.file = file
		threads[i] = thread.create_and_start_with_poly_data(&reader, proc(reader: ^Reader) {
			reader.tree = syntax.tree(reader.file)
		})
	}
	for worker in threads {
		thread.join(worker)
		thread.destroy(worker)
	}
	for reader in readers {
		testing.expect_value(t, reader.tree, readers[0].tree)
	}
}

@(test)
a_snapshot_of_a_buffer_does_not_follow_later_edits :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)

	buffer: text.Buffer
	defer text.destroy_buffer(&buffer)
	text.set_content(&buffer, "package game\n")
	file := syntax.create_from_buffer(&pool, "main.odin", 1, buffer)
	defer syntax.release(file)
	text.replace(&buffer, 0, len(buffer.content), "something else")
	testing.expect_value(t, file.text, "package game\n")
	testing.expect_value(t, len(file.lines), 2)
	testing.expect_value(t, virtual.arena_total_used(file.arena) > 0, true)
}

@(test)
every_prefix_of_a_program_parses_without_crashing :: proc(t: ^testing.T) {
	program := #load("../../src/text/position.odin", string)
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	for length in 0 ..= len(program) {
		file := syntax.create(&pool, "main.odin", 1, program[:length])
		defer syntax.release(file)
		_ = syntax.path_at(file, length, context.temp_allocator)
	}
}

@(private = "file")
expect_declarations :: proc(t: ^testing.T, code: string, names: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	parsed: Parsed
	parse_marked(t, &parsed, code)
	defer destroy_parsed(t, &parsed)
	found := make([dynamic]string)
	for declaration in syntax.tree(parsed.file).decls {
		#partial switch value in declaration.derived {
		case ^ast.Value_Decl:
			append(&found, value.names[0].derived.(^ast.Ident).name)
		case ^ast.Import_Decl:
			append(&found, value.fullpath)
		}
	}
	testing.expect_value(t, fmt.tprint(found[:]), fmt.tprint(names), loc = loc)
	testing.expect(t, len(syntax.errors(parsed.file)) > 0, "the unclosed type is not reported", loc = loc)
}

@(test)
an_unclosed_type_keeps_the_declarations_after_it :: proc(t: ^testing.T) {
	openings := []string{
		"struct {",
		"struct {\n\thealth: int,",
		"struct {\n\thealth: int",
		"struct {\n\tusing entity: Entity,\n\ta, b: int,",
		"struct #packed {\n\thealth: int,",
		"enum {\n\tIdle,",
		"enum {\n\tIdle",
		"enum int {",
		"union {\n\tint,",
		"union {",
		"bit_field u8 {\n\ta: int | 2,",
	}
	for opening in openings {
		expect_declarations(t, fmt.tprintf("package game\n\nPlayer :: %s\n\nheal :: proc(p: ^Player) {{}}\n\nlives := 3\n", opening), {"Player", "heal", "lives"})
		expect_declarations(t, fmt.tprintf("package game\n\nPlayer :: %s\n\n@(private)\nheal :: proc(p: ^Player) {{}}\n", opening), {"Player", "heal"})
		expect_declarations(t, fmt.tprintf("package game\n\nPlayer :: %s\n\nimport \"core:fmt\"\n\nlives := 3\n", opening), {"Player", "\"core:fmt\"", "lives"})
	}
}

@(test)
parameters_with_inferred_types_may_span_lines :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	parsed: Parsed
	parse_marked(t, &parsed, "package game\n\nheal :: proc(\n\tamount := 1,\n\tlimit := 2,\n) {}\n")
	defer destroy_parsed(t, &parsed)
	testing.expect_value(t, len(syntax.errors(parsed.file)), 0)
}

@(test)
endless_nesting_is_an_error_and_fits_a_worker_stack :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {before, open, middle, close, after: string}{
		{"x := ", "(", "1", ")", ""},
		{"x: ", "[1]", "int", "", ""},
		{"x: ", "^", "int", "", ""},
		{"x := ", "!", "a", "", ""},
		{"x := ", "f(", "1", ")", ""},
		{"x := ", "f[", "1", "]", ""},
		{"x := ", "T{", "1", "}", ""},
		{"x := ", "proc() { x := ", "1", "}", ""},
		{"x: ", "proc(a: ", "int", ")", ""},
		{"x :: ", "struct { a: ", "int", "}", ""},
		{"x := 1", " + 1", "", "", ""},
		{"x := 1", " if a else 1", "", "", ""},
		{"x := 1", " or_else 1", "", "", ""},
		{"x := a", ".b", "", "", ""},
		{"x := a", "()", "", "", ""},
		{"x := ", "#force_inline ", "f()", "", ""},
		{"", "when a { ", "", "}", ""},
		{"m :: proc() { ", "if a { ", "", "}", "}"},
		{"m :: proc() { if a {}", " else if a {}", "", "", "}"},
		{"m :: proc() { ", "for a { ", "", "}", "}"},
		{"m :: proc() { ", "{ ", "", "}", "}"},
		{"m :: proc() { ", "defer ", "f()", "", "}"},
		{"x := ", "asm(", "int", ")", ""},
	}
	for c in cases {
		parsed: Parsed
		parse_marked(t, &parsed, strings.concatenate({"package game\n\nbefore :: 1\n", c.before, strings.repeat(c.open, 100_000), c.middle, strings.repeat(c.close, 100_000), c.after, "\n"}))
		defer destroy_parsed(t, &parsed)
		visitor := thread.create_and_start_with_poly_data(parsed.file, proc(file: ^syntax.File) {
			_ = syntax.path_at(file, len(file.text) / 2, context.temp_allocator)
			free_all(context.temp_allocator)
		})
		thread.join(visitor)
		thread.destroy(visitor)

		is_reported: bool
		for error in syntax.errors(parsed.file) {
			is_reported ||= strings.contains(error.message, "nested too deeply")
		}
		testing.expectf(t, is_reported, "%s was not reported", c.open)
		testing.expect(t, len(syntax.tree(parsed.file).decls) >= 1)
	}
}

@(test)
many_line_continuations_do_not_overflow_the_stack :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	parsed: Parsed
	parse_marked(t, &parsed, strings.concatenate({"package game\n\nx := 1 +", strings.repeat(" \\\n", 200_000), " 2\n"}))
	defer destroy_parsed(t, &parsed)
	testing.expect_value(t, len(syntax.errors(parsed.file)), 0)
}

@(test)
a_closing_brace_belongs_to_the_block_around_it :: proc(t: ^testing.T) {
	bodies := []string{
		"main :: proc() {\n\ta()\nx := y\n\tb()\n}\n",
		"main :: proc() {\n\tif a {\n\tx := y\n\t\tb()\n\t}\n}\n",
		"main :: proc() {\n\tfor {\n\tx := y\n\t\tb()\n\t}\n}\n",
		"main :: proc()\n{\nx := y\n\tb()\n}\n",
		"main :: proc() {\n\tswitch a {\n\tcase 1: x := y\n\t\tb()\n\t}\n}\n",
		"main :: proc() {\n\t{\n\tx := y\n\t\tb()\n\t}\n}\n",
	}
	for body in bodies {
		for line_end in ([]string{"\n", "\r\n"}) {
			code, _ := strings.replace_all(fmt.tprintf("package game\n\n%s", body), "\n", line_end, context.temp_allocator)
			parsed: Parsed
			parse_marked(t, &parsed, code)
			defer destroy_parsed(t, &parsed)
			testing.expectf(t, len(syntax.errors(parsed.file)) == 0, "%q has errors: %v", code, syntax.errors(parsed.file))
		}
	}
}
@(test)
a_half_typed_expression_keeps_the_statement_on_the_next_line :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for half in ([]string{"speed := 1 +", "facing: Direction = .", "facing = ."}) {
		for next in ([]string{"if ready {}", "return 1", "player.health = 2"}) {
			parsed: Parsed
			parse_marked(t, &parsed, fmt.tprintf("package game\n\nmain :: proc() {{\n\t%s\n\t%s\n}}\n", half, next))
			defer destroy_parsed(t, &parsed)
			if half == "speed := 1 +" && next == "player.health = 2" {
				continue
			}
			main := syntax.tree(parsed.file).decls[0].derived.(^ast.Value_Decl)
			body := main.values[0].derived.(^ast.Proc_Lit).body.derived.(^ast.Block_Stmt)
			testing.expectf(t, len(body.stmts) == 2, "%q before %q leaves %d statements", half, next, len(body.stmts))
		}
	}
}

@(test)
a_line_that_ends_at_a_period_keeps_its_receiver_and_the_next_statement :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lines := []string{"found := player.", "attack(player.", "attack(enemy, player.", "attack(nearest(player.", "found := (player.", "found := Team{leader = player.", "enemies[player.", "attack(player->", "if player.", "if ready && player.", "if found := player.", "if found, ok := player.", "for i := 0; i < player.", "switch player.", "switch found := player."}
	for line in lines {
		for next in ([]string{"health = 2", "attack(enemy)", "return", "if ready {}", "when READY {}", "(^int)(health)^ = 2", "[]int{}[0] = 1"}) {
			parsed: Parsed
			parse_marked(t, &parsed, fmt.tprintf("package game\n\nmain :: proc() {{\n\t%s\n\t%s\n}}\n", line, next))
			defer destroy_parsed(t, &parsed)
			main := syntax.tree(parsed.file).decls[0].derived.(^ast.Value_Decl)
			body := main.values[0].derived.(^ast.Proc_Lit).body.derived.(^ast.Block_Stmt)
			testing.expectf(t, len(body.stmts) == 2, "%q before %q leaves %d statements", line, next, len(body.stmts))
			receiver_count := 0
			visitor := ast.Visitor {
				data = &receiver_count,
				visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
					if node == nil {
						return nil
					}
					if selector, is_selector := node.derived.(^ast.Selector_Expr); is_selector && selector.field.name == "" {
						(^int)(visitor.data)^ += 1
					}
					return visitor
				},
			}
			ast.walk(&visitor, body)
			testing.expectf(t, receiver_count == 1, "%q before %q keeps %d receivers", line, next, receiver_count)
		}
	}
}

@(test)
a_missing_value_in_a_list_keeps_the_values_after_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lines := []string{"turn(speed = , north)", "turn(1 + , north)", "turn(, north)", "turn(cast(int), north)", "turn((), north)", "team := Team{leader = , north}", "team := []int{1, , north}", "turn(teams[], north)", "turn(enemies[1 + ], north)", ")", "], 1", "x := ) + 1", ") ) ]"}
	for line in lines {
		parsed: Parsed
		parse_marked(t, &parsed, fmt.tprintf("package game\n\nmain :: proc() {{\n\t%s\n\tattack(enemy)\n}}\n", line))
		defer destroy_parsed(t, &parsed)
		main := syntax.tree(parsed.file).decls[0].derived.(^ast.Value_Decl)
		body := main.values[0].derived.(^ast.Proc_Lit).body.derived.(^ast.Block_Stmt)
		Search :: struct {
			norths, enemies: int,
		}
		search: Search
		visitor := ast.Visitor {
			data = &search,
			visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
				if node == nil {
					return nil
				}
				if ident, is_ident := node.derived.(^ast.Ident); is_ident {
					search := (^Search)(visitor.data)
					search.norths += int(ident.name == "north")
					search.enemies += int(ident.name == "enemy")
				}
				return visitor
			},
		}
		ast.walk(&visitor, body)
		testing.expectf(t, search.norths == strings.count(line, "north"), "%q loses the value after the missing one", line)
		testing.expectf(t, search.enemies == 1, "%q loses the next statement", line)
	}
}

@(private = "file")
Boundary_Check :: struct {
	file:   ^syntax.File,
	strays: [dynamic]string,
}

@(test)
nodes_of_broken_code_stay_inside_the_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	for code in ([]string{
		"drop :: proc(pool: ^Pool($T, foreign $N), index: int) {}",
		"drop :: proc(pool: ^Pool($T, :=$N), index: int) {}",
		"drop :: proc(pool: ^Pool($T,  -> T {}",
		"main :: proc() { open(1, :=2) }",
		"main :: proc() { open(1, , 2); size.",
		"main :: proc() { a := entity.size.x \"*\n",
		"import",
		"@(",
		"using",
		"foreign",
		"main :: proc() { for",
		"main :: proc() { case",
		"Entity :: struct { using",
		"main :: proc() { entity->",
		"main :: proc() { break",
		"main :: proc() { x[",
		"main :: proc() { #",
		"main :: proc() { $",
	}) {
		check := Boundary_Check {
			file   = syntax.create(&pool, "main.odin", 1, strings.concatenate({"package game\n", code})),
			strays = make([dynamic]string),
		}
		defer syntax.release(check.file)
		visitor := ast.Visitor {
			data = &check,
			visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
				check := (^Boundary_Check)(visitor.data)
				if node != nil && !(0 <= node.pos.offset && node.pos.offset <= node.end.offset && node.end.offset <= len(check.file.text)) {
					append(&check.strays, fmt.tprintf("%v from %d to %d of %d", reflect.union_variant_typeid(node.derived), node.pos.offset, node.end.offset, len(check.file.text)))
				}
				return visitor if node != nil else nil
			},
		}
		for declaration in syntax.tree(check.file).decls {
			ast.walk(&visitor, declaration)
		}
		testing.expectf(t, len(check.strays) == 0, "%q: %v", code, check.strays[:])
	}
}

@(test)
a_name_that_is_no_statement_is_the_field_of_the_line_before :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	bodies := []string{
		"x := player.\n\thealth\n",
		"x := player.\nhealth // of the player\n",
		"attack(player.\n\tposition)\n",
		"attack(player.\n\tposition, 1)\n",
		"x := []int{player.\n\thealth}\n",
		"{\n\t\tx := Team{size = player./* a\n*/health}\n\t}\n",
		"x := enemies[player.\n\ttarget]\n",
		"x := Team{size = player.\n\tsize, count = 2}\n",
		"Held :: struct {\n\t\tpool: runtime.\n\t\tAllocator,\n\t}\n",
		"Held :: union {\n\t\truntime.\n\t\tAllocator,\n\t\tint,\n\t}\n",
		"run(proc() {\n\t\tattack(player.\n\t\tposition, 1)\n\t})\n",
		"attack(player.\n\tposition, \"a = 1\", is_loud = true)\n",
		"attack(player.\n\tposition, ready ? 1 : 2)\n",
	}
	for body in bodies {
		parsed: Parsed
		parse_marked(t, &parsed, fmt.tprintf("package game\n\nmain :: proc() {{\n\t%s}}\n", body))
		defer destroy_parsed(t, &parsed)
		testing.expectf(t, len(syntax.errors(parsed.file)) == 0, "%q has errors: %v", body, syntax.errors(parsed.file))
	}
}

@(test)
a_field_being_typed_leaves_the_statement_below_alone :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	bodies := []string{
		"x := player.\n\tdata, ok := m[\"a\"]\n",
		"x := player.\n\tdata, ok = m[\"a\"]\n",
		"run(proc() {\n\t\tx := player.\n\t\tdata, ok := m[\"a\"]\n\t})\n",
		"run(Team{update = proc() {\n\t\tx := player.\n\t\tdata, ok := m[\"a\"]\n\t}})\n",
	}
	for body in bodies {
		parsed: Parsed
		source := fmt.tprintf("package game\n\nmain :: proc() {{\n\t%s}}\n", body)
		parse_marked(t, &parsed, source)
		defer destroy_parsed(t, &parsed)
		errors := syntax.errors(parsed.file)
		if testing.expectf(t, len(errors) == 1, "%q has errors: %v", body, errors) {
			testing.expect_value(t, errors[0].offset, strings.index(source, "player.") + len("player."))
		}
	}
}

@(test)
a_field_being_typed_in_an_open_bracket_leaves_the_statement_below_alone :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	typed := []string{"x := (b.", "x := {1, b.", "x := {b.", "x := T{b.", "x := T{a = b.", "f(b.", "f(1, b.", "x := a[b.", "x := T{f(b."}
	below := []string{"n, err := g()", "a, b = b, a", "n, err: int", "a, b = g(T{size = 1})", "n, err := g(\n\t\t1,\n\t)"}
	for line in typed {
		for next in below {
			parsed: Parsed
			source := fmt.tprintf("package game\n\nmain :: proc() {{\n\t%s\n\t%s\n}}\n\nafter :: 1\n", line, next)
			parse_marked(t, &parsed, source)
			defer destroy_parsed(t, &parsed)
			testing.expectf(t, has_statement_of_two_names(parsed.file, strings.index(source, next)), "%q swallows %q", line, next)
		}
	}
}

@(private = "file")
has_statement_of_two_names :: proc(file: ^syntax.File, offset: int) -> bool {
	Search :: struct {
		offset: int,
		found:  bool,
	}

	search := Search{offset = offset}
	visitor := ast.Visitor {
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				return nil
			}
			#partial switch statement in node.derived {
			case ^ast.Value_Decl:
				search.found ||= node.pos.offset == search.offset && len(statement.names) == 2
			case ^ast.Assign_Stmt:
				search.found ||= node.pos.offset == search.offset && len(statement.lhs) == 2
			}
			return visitor
		},
		data  = &search,
	}
	for declaration in syntax.tree(file).decls {
		ast.walk(&visitor, declaration)
	}
	return search.found
}

@(test)
a_file_says_when_indentation_decided_how_it_was_read :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	dedented := []string{
		"package game\n\nmain :: proc() {\n\tif ready {\n\t\ta()\n\t}\n\nhelper :: proc() {}\n",
		"package game\n\nmain :: proc() {\n\ta := player.\nwarp(1)\n}\n",
		"package game\n\nmain :: proc() {\n\ta := []int\n\t\t1,\n\t\t2,\n\t}\n}\n",
	}
	for code in dedented {
		parsed: Parsed
		parse_marked(t, &parsed, code)
		defer destroy_parsed(t, &parsed)
		testing.expectf(t, syntax.is_read_by_indentation(parsed.file), "not said of:\n%s", code)
	}
	plain := []string{
		"package game\n\nmain :: proc() {}\n",
		"package game\n\nmain :: proc() {\n\ta(1,\n",
		"package game\n\nscore := )\n",
		"package game\n\nPoint :: struct {\n",
	}
	for code in plain {
		parsed: Parsed
		parse_marked(t, &parsed, code)
		defer destroy_parsed(t, &parsed)
		testing.expectf(t, !syntax.is_read_by_indentation(parsed.file), "said of:\n%s", code)
	}
}
