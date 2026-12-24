package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(test)
the_outline_lists_procedures_and_values :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

import "core:fmt"

MAX_HEALTH :: 100
speed: f32 = 2.5
score := 0

heal :: proc(amount: int) -> (healed: int) {
	bonus := 2
	return amount * bonus
}

area :: proc{area_circle, area_rect}
`, `
constant MAX_HEALTH: 100
variable speed: f32 = 2.5
variable score: = 0
function heal: proc(amount: int) -> (healed: int)
function area: proc{area_circle, area_rect}
`)
}

@(test)
the_outline_shows_what_types_consist_of :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

Direction :: enum u8 {
	North = 1,
	South,
}
Player :: struct($T: typeid) {
	using entity: Entity,
	x, y: f32 ,
	bounds: struct {
		width: int,
	},
	facing: enum { Left, Right },
	items: map[string]struct { count: int },
}
Shape :: union { Circle, Square }
Flags :: bit_field u8 {
	is_alive: bool | 1,
}
Directions :: bit_set[Direction]
Meters :: distinct f32
`, `
enum Direction: enum u8
	enum_member North: 1
	enum_member South
struct Player: struct($T: typeid)
	field entity: using Entity
	field x: f32
	field y: f32
	field bounds: struct
		field width: int
	field facing: enum
		enum_member Left
		enum_member Right
	field items: map[string]struct { count: int }
		field count: int
struct Shape: union
struct Flags: bit_field u8
	field is_alive: bool | 1
enum Directions: bit_set[Direction]
class Meters: distinct f32
`)
}

@(test)
the_outline_groups_foreign_blocks_and_when_branches :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

foreign import lib "system:game"

@(default_calling_convention = "c")
foreign lib {
	init :: proc(width: i32) ---
	version: cstring
}

when ODIN_OS == .Windows {
	SLASH :: '\\'
} else when ODIN_OS == .Darwin {
	open :: proc() {}
} else {
	SLASH :: '/'
	when ODIN_DEBUG {
		trace :: proc() {}
	}
}
`, `
module lib: foreign import "system:game"
namespace foreign lib
	function init: proc(width: i32)
	variable version: cstring
namespace when ODIN_OS == .Windows
	constant SLASH: '\\'
namespace else when ODIN_OS == .Darwin
	function open: proc()
namespace else
	constant SLASH: '/'
	namespace when ODIN_DEBUG
		function trace: proc()
`)
}

@(test)
the_outline_marks_tests_and_deprecated_names :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

@(test)
heals_a_player :: proc(t: ^testing.T) {}

@(deprecated = "use heal")
cure :: proc() {}
`, `
function heals_a_player: @(test) proc(t: ^testing.T)
function cure: proc() (deprecated)
`)
}

@(test)
the_outline_shows_procedures_and_types_inside_of_procedures :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

run :: proc() {
	Step :: struct { depth: int }
	LIMIT :: 10
	visit :: proc(step: Step) {
		inner :: proc() {}
	}
	visit({})
}
`, `
function run: proc()
	struct Step: struct
		field depth: int
	function visit: proc(step: Step)
		function inner: proc()
`)
}

@(test)
the_outline_covers_whole_declarations_with_their_attributes :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

<symbol|@(private)
<name|heal|> :: proc(amount: int) {
	apply(amount)
}|>

Player :: struct {
	<symbol|<name|name|>: string|>, // "é𝄞"
	<symbol|<name|health|>, armor: int|>,
}

<symbol|foreign <name|lib|> {
	<symbol|<name|init|> :: proc() ---|>
}|>

<symbol|<name|when|> ODIN_DEBUG {
	<symbol|<name|LEVEL|> :: 1|>
}|> <symbol|<name|else|> {
}|>
`, `
function heal: proc(amount: int)
struct Player: struct
	field name: string
	field health: int
	field armor: int
namespace foreign lib
	function init: proc()
namespace when ODIN_DEBUG
	constant LEVEL: 1
namespace else
`)
}

@(test)
the_outline_survives_code_that_is_being_typed :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

heal :: proc(amount: int) {
	player.
}

Player :: struct {
	name: ,
	health
}

cure ::

LIMIT :: 10
`, `
function heal: proc(amount: int)
struct Player: struct
	field name
	field health
constant cure
constant LIMIT: 10
`)
}

@(test)
the_outline_leaves_out_blank_names :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

_ :: strings
Header :: struct {
	size: int,
	_:    [4]byte,
}
`, `
struct Header: struct
	field size: int
`)
}

@(test)
an_editor_without_an_outline_gets_a_flat_list_of_symbols :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(`
package game

Player :: struct {
	health: int,
}
heal :: proc() {}
`)
	options := testkit.default_options()
	options.wants_flat_symbols = true
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	symbols, _ := testkit.request_result(client, "textDocument/documentSymbol", document_params(client, "main.odin"), []lsp.Workspace_Symbol)
	names := make([dynamic]string)
	for symbol in symbols {
		testing.expect_value(t, symbol.location.uri, testkit.uri_in(client, "main.odin"))
		append(&names, fmt.tprintf("%s in %q", symbol.name, symbol.container_name))
	}
	testing.expect_value(t, strings.join(names[:], ", "), `Player in "", health in "Player", heal in ""`)
}

@(test)
the_outline_of_a_closed_file_has_the_types_inside_of_procedures :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

load :: proc() {
	Entry :: struct { name: string }
	read :: proc() {
		State :: enum { Open }
	}
}
`, `
function load: proc()
	struct Entry: struct
		field name: string
	function read: proc()
		enum State: enum
			enum_member Open
`, is_open = false)
}
