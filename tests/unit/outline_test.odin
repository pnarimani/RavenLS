package unit_tests

import "../../src/arenas"
import "../../src/syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
expect_outline :: proc(t: ^testing.T, code: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	file := syntax.create(&pool, "main.odin", 1, code)
	defer syntax.release(file)
	lines := make([dynamic]string)
	statements := slice.to_dynamic(syntax.outline(file).decls[:])
	for i := 0; i < len(statements); i += 1 {
		statement := statements[i]
		if choice, is_choice := statement.derived.(^ast.When_Stmt); is_choice {
			append(&statements, ..choice.body.derived.(^ast.Block_Stmt).stmts)
		}
		declaration := statement.derived.(^ast.Value_Decl) or_continue
		name := declaration.names[0]
		written := strings.split_lines(code)[name.pos.line - 1][name.pos.column - 1:]
		testing.expect_value(t, code[name.pos.offset:name.end.offset], written[:name.end.offset - name.pos.offset], loc = loc)
		line := code[name.pos.offset:name.end.offset]
		if table, is_table := declaration.values[0].derived.(^ast.Comp_Lit); is_table {
			line = fmt.tprintf("%s %d %s", line, len(table.elems), code[table.end.offset - 1:table.end.offset])
		}
		if literal, is_procedure := declaration.values[0].derived.(^ast.Proc_Lit); is_procedure {
			body := literal.body.derived.(^ast.Block_Stmt)
			line = fmt.tprintf("%s %d %s", line, len(body.stmts), code[body.end.offset - 1:body.end.offset])
		}
		append(&lines, line)
	}
	expect_lines(t, lines[:], expected, loc)
}

@(test)
an_outline_leaves_out_what_procedures_do :: proc(t: ^testing.T) {
	expect_outline(t, `
package game

heal :: proc() { x := 1; if x == 1 { x = 2 } }
empty :: proc() {}
tricky :: proc() {
	a := "}"
	b := '}'
	c := "\"}"
	d := '\''
	// }
	/* } /* } */ } */
}; behind :: 1
LIMIT :: 5
after :: proc() { größe := 1 }
last :: 1
`, {"heal 0 }", "empty 0 }", "tricky 0 }", "behind", "LIMIT", "after 0 }", "last"})
	expect_outline(t, "package game\n\nraw :: proc() { a := `}\n}\n` }\nlast :: 1\n", {"raw 0 }", "last"})
}

@(test)
an_outline_reads_everything_when_a_body_has_no_clear_end :: proc(t: ^testing.T) {
	expect_outline(t, "package game\n\nheal :: proc() { x := 1 }\nbroken :: proc() {\n\tx := 1\n\nafter :: 1\n", {"heal 0 }", "broken 1 \n", "after"})
	expect_outline(t, "package game\n\nbroken :: proc() { a := \"x\n}\nafter :: 1\n", {"broken 1 }", "after"})
	expect_outline(t, "package game\n\nbroken :: proc() { a := \"x\n}\nname :: \"b\"\nother :: proc() { b := 1 }\nafter :: 1\n", {"broken 1 }", "name", "other 0 }", "after"})
}

@(test)
an_outline_leaves_out_what_tables_hold :: proc(t: ^testing.T) {
	expect_outline(t, "package game\n\nprimes := []int{\n\t2,\n\t3,\n}\nnames :: [2][]string{{\"}\"}, {}}\nlast :: 1\n", {"primes 0 }", "names 0 }", "last"})
}

@(test)
an_outline_keeps_declarations_behind_a_condition :: proc(t: ^testing.T) {
	expect_outline(t, "package game\n\nwhen true {\n\theal :: proc() { x := 1 }\n}\nfirst :: 1\n", {"first", "heal 0 }"})
}

when .Thread not_in ODIN_SANITIZER_FLAGS {
	@(test)
	a_shared_file_gives_no_outline :: proc(t: ^testing.T) {
		testing.expect_assert(t, "an outline replaces the tree, so nobody else may hold the file")
		sources: arenas.Pool
		arenas.init(&sources, syntax.ARENA_LIMITS)
		file := syntax.create(&sources, "/work/main.odin", 1, "package main\n")
		syntax.retain(file)
		_ = syntax.outline(file)
	}
}
