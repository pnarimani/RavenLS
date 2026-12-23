package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"

@(test)
declarations_and_blocks_fold_down_to_their_closing_line :: proc(t: ^testing.T) {
	expect_folds(t, `
package game

Player :: struct {<fold|
	name:   string,
	health: int,|>
}

Direction :: enum {<fold|
	North,|>
}

Shape :: union #no_nil {<fold|
	Circle,|>
}

heal :: proc(amount: int) {<fold|
	if amount > 0 {<fold|
		apply(amount)|>
	} else {<fold|
		ignore()|>
	}
	for i in 0 ..< 3 {<fold|
		{<fold|
			wait()|>
		}|>
	}|>
}

foreign lib {<fold|
	init :: proc() ---|>
}

when ODIN_DEBUG {<fold|
	LEVEL :: 1|>
}

short :: proc() { return }
empty :: proc() {
}
`)
}

@(test)
lists_and_literals_fold :: proc(t: ^testing.T) {
	expect_folds(t, `
package game

draw :: proc(<fold|
	x: int,
	y: int,|>
) -> (<fold|
	ok: bool,|>
) {<fold|
	print(<fold|
		"x",
		x,|>
	)|>
}

area :: proc{<fold|
	area_circle,
	area_rect,|>
}

names := []string{<fold|
	"a",
	"b",|>
}

@(<fold|
	private,
	require_results,|>
)
two :: proc() -> int { return 2 }

foreign import lib {<fold|
	"system:a",
	"system:b",|>
}
`)
}

@(test)
only_the_longest_fold_of_a_line_is_offered_to_editors_that_fold_lines :: proc(t: ^testing.T) {
	expect_folds(t, `
package game

table := make_table({<fold|
	size = 2,
	each = proc() {<fold|
		step()|>
	},|>
})
`)
}

@(test)
cases_fold_without_the_next_case :: proc(t: ^testing.T) {
	expect_folds(t, `
package game

act :: proc(key: Key) {<fold|
	switch key {<fold|
	case .Left, .Right:<fold|
		turn()
		wait()|>

	case .Up,
	     .Down:<fold|
		switch {<fold|
		case jump():<fold|
			fall()|>|>
		}|>
	case .Quit: exit()
	case:<fold|
		wait()|>|>
	}|>
}
`)
}

@(test)
imports_comments_and_raw_strings_fold :: proc(t: ^testing.T) {
	expect_folds(t, strings_with_ticks(`
// Copyright of the game<fold: comment|
// and its players|>
package game

import "core:fmt"<fold: imports|
// for names
import "core:strings"

@(require)
import "core:os"
foreign import lib "system:lib"|>

/*<fold: comment|
	Heals { everyone
*/|>
heal :: proc() {} // now
// or never

// alone
HELP :: ~<fold|
	{ usage
	(|>
~
import "core:mem"
`))
}

@(private = "file")
strings_with_ticks :: proc(source: string) -> string {
	bytes := make([]byte, len(source), context.temp_allocator)
	for character, i in transmute([]byte)source {
		bytes[i] = character if character != '~' else 96
	}
	return string(bytes)
}

@(test)
brackets_inside_of_text_do_not_fold :: proc(t: ^testing.T) {
	expect_folds(t, `
package game

open :: proc() {<fold|
	a := "{ \" ("
	b := '{'
	c := '\''
	/* { /* ( */ [ */ // {|>
}
`)
	expect_folds(t, strings_with_ticks(`
package game

open :: proc() {<fold|
	a := "\\"; if a {<fold|
		b()|>
	}
	c := ~\~; if c {<fold|
		d()|>
	}
	print(<fold|
		"\")",
		'\'',
		a,|>
	)
	/*<fold: comment|
		/* { */
		(
	*/|>
	e()|>
}
`))
}

@(test)
folds_survive_a_missing_brace :: proc(t: ^testing.T) {
	expect_folds(t, `
package game

heal :: proc() {<fold|
	if is_dead( {
		revive()
	for i in 0 ..< 3 {<fold|
		wait()|>
	}|>
}

cure :: proc() {<fold|
	name := "unfinished
	wait()|>
}
}
`)
}

@(test)
editors_that_fold_characters_get_exact_places :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.folds_characters = true
	files, _ := testkit.parse_project("package game\n")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_folds(client, `
=== player.odin
package game

/* "é𝄞"<fold: comment|
*/|> table := make_table(<fold|{<fold|
	size = 2,
|>}|>)
`)
	expect_folds(client, "=== comment.odin\npackage game\n\nx := 1 /* one */ + 2 /* two */\n")
	testkit.open_document(client, "lines.odin", "package game\n\nx := a({\n\ty = 1,\n}, {\n\tz = 1,\n})\n")
	params := lsp.Text_Document_Params{{testkit.uri_in(client, "lines.odin")}}
	folds, _ := testkit.request_result(client, "textDocument/foldingRange", params, []lsp.Folding_Range)
	if testing.expect_value(t, len(folds), 3) {
		testing.expect_value(t, [2]u32{folds[0].start_line, folds[0].end_line}, [2]u32{2, 6})
		testing.expect_value(t, [2]u32{folds[1].start_line, folds[1].end_line}, [2]u32{2, 4})
		testing.expect_value(t, [2]u32{folds[2].start_line, folds[2].end_line}, [2]u32{4, 6})
	}
}
