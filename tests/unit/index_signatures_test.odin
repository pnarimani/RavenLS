package unit_tests

import "../../src/index"
import "../../src/workspace"
import "core:fmt"
import "core:strings"
import "core:testing"

describe :: proc(declaration: index.Declaration) -> string {
	kind, _ := strings.replace_all(strings.to_lower(fmt.tprint(declaration.kind), context.temp_allocator), "_", " ", context.temp_allocator)
	line := fmt.tprintf("%s %s", kind, declaration.name)
	if declaration.signature != "" {
		line = fmt.tprintf("%s | %s", line, declaration.signature)
	}
	for flag in declaration.flags {
		line = fmt.tprintf("%s #%v", line, flag)
	}
	return line
}

@(private = "file")
expect_descriptions :: proc(t: ^testing.T, source: string, expected: []string, settings := workspace.Settings{}, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, source, settings, loc)
	defer stop_index(indexed)
	lines := make([dynamic]string)
	for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE)) {
		append(&lines, describe(found))
	}
	expect_lines(t, lines[:], expected, loc)
}

@(test)
every_kind_of_declaration_is_told_apart :: proc(t: ^testing.T) {
	expect_descriptions(t, `
package game

import "core:strings"

heal :: proc(player: ^Player, amount := 5) -> (health: int, ok: bool) { return 1, true }
draw :: proc{draw_player, draw_enemy}
Player :: struct { health: int }
Pool :: struct($T: typeid, $N: int) { items: [N]T }
Shape :: union { Player, int }
Direction :: enum u8 { North, South }
Directions :: bit_set[Direction; u8]
Color :: bit_field u32 { red: u8 | 8 }
Builder :: strings.Builder
Score :: distinct int
Path :: distinct [dynamic]Player
Names :: []string
Callback :: #type proc "c" (data: rawptr)
Handler :: proc(event: int)
MAX :: 100
TITLE : string : "Pong"
speed: f32
lives := 3
limit: int = 7
`, {
		"procedure heal | proc(player: ^Player, amount := 5) -> (health: int, ok: bool)",
		"procedure group draw | proc{draw_player, draw_enemy}",
		"struct Player | struct",
		"struct Pool | struct($T: typeid, $N: int) #Generic",
		"union Shape | union",
		"enum Direction | enum u8",
		"bit set Directions | bit_set[Direction; u8]",
		"bit field Color | bit_field u32",
		"alias Builder | strings.Builder #Renames",
		"type Score | distinct int #Distinct",
		"type Path | distinct [dynamic]Player #Distinct",
		"type Names | []string #Renames",
		"type Callback | #type proc \"c\" (data: rawptr) #Renames",
		"type Handler | proc(event: int) #Renames",
		"constant MAX | 100",
		"constant TITLE | string : \"Pong\"",
		"variable speed | f32",
		"variable lives | = 3",
		"variable limit | int = 7",
	})
}

@(test)
a_signature_fits_on_one_line_without_comments :: proc(t: ^testing.T) {
	expect_descriptions(t, `
package game

heal :: proc(
	player: ^Player, // who
	/* how much, /* really */ */
	title := "a  // b",
	letter := ' ',
) -> (
	ok: bool,
) { return true }
`, {"procedure heal | proc(player: ^Player, title := \"a  // b\", letter := ' ') -> (ok: bool)"})
}

@(test)
a_huge_value_is_cut_between_characters :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	text := strings.repeat("ä", 1_000)
	indexed := start_index(t, fmt.tprintf("package game\n\nLONG :: \"%s\"\n", text))
	defer stop_index(indexed)
	signature := index.declarations_in_package(indexed.snapshot, at(WORKSPACE))[0].signature
	testing.expect(t, len(signature) <= index.MAX_SIGNATURE_LENGTH)
	testing.expect(t, strings.has_suffix(signature, "ä..."))
}

@(test)
attributes_and_file_tags_decide_who_sees_a_declaration :: proc(t: ^testing.T) {
	expect_descriptions(t, `
package game

open :: 1
@(private) package_only :: 1
@private also_package_only :: 1
@(private = "package") spelled_out :: 1
@(private = "file") file_only :: 1
@(deprecated = "use heal") cure :: proc() {}
@(test) heals :: proc() {}
@(builtin) size :: proc() {}
@(require_results, private = "file", deprecated = "old") many :: proc() {}

@(private)
foreign library {
	hidden :: proc() ---
	@(private = "file") more_hidden :: proc() ---
}
`, {
		"constant open | 1",
		"constant package_only | 1 #Package_Private",
		"constant also_package_only | 1 #Package_Private",
		"constant spelled_out | 1 #Package_Private",
		"constant file_only | 1 #File_Private",
		"procedure cure | proc() #Deprecated",
		"procedure heals | proc() #Test",
		"procedure size | proc() #Builtin",
		"procedure many | proc() #File_Private #Deprecated",
		"procedure hidden | proc() #Package_Private #Foreign",
		"procedure more_hidden | proc() #File_Private #Foreign",
	})
	expect_descriptions(t, "#+private\npackage game\n\nheal :: 1\n", {"constant heal | 1 #Package_Private"})
	expect_descriptions(t, "#+private file\npackage game\n\nheal :: 1\n", {"constant heal | 1 #File_Private"})
}
