package unit_tests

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
}
