package integration_tests

import "core:testing"

@(test)
hints_name_the_types_and_parameters_of_core_and_vendor :: proc(t: ^testing.T) {
	expect_hints(t, `=== main.odin
package game

import "core:c/libc"
import "core:os"
import "core:strings"
import rl "vendor:raylib"

draw :: proc() {
	builder«: strings.Builder» := strings.builder_make()
	text«: string» := strings.to_string(builder)
	file«: ^os.File», err«: os.Error» := os.open(text)
	mouse«: rl.Vector2» := rl.GetMousePosition()
	number«: libc.long» := libc.strtol(«nptr:»"1", «endptr:»nil, «base:»10)
	rl.InitWindow(«width:»800, «height:»450, «title:»"game")
	strings.write_string(&builder, "x")
}
=== ravenls.json5
{"inlay_hints": {"declaration_types": true, "multiple_result_types": true}}
`)
}

@(test)
hints_show_values_computed_from_core_and_vendor :: proc(t: ^testing.T) {
	expect_hints(t, `=== main.odin
package game

import "core:mem"
import "core:time"
import rl "vendor:raylib"

TIMEOUT :: 2 * time.Second«= 2000000000»
PAGE :: 4 * mem.Kilobyte«= 4096»
LAST :: max(u16) - 1«= 65534»
PIXEL :: size_of(rl.Color)«= 4»

Key :: enum {
	Up = int(rl.KeyboardKey.UP),
	Next«= 266»,
}
=== ravenls.json5
{"inlay_hints": {"enum_values": true, "constant_values": true}}
`)
}

@(test)
hints_follow_value_expansion_and_compression :: proc(t: ^testing.T) {
	expect_hints(t, `
package game

Position :: struct { x: int, y: f32 }

main :: proc(position: Position) {
	x«: int», y«: f32» := **position
	mixed«: struct {v0: int, v1: string}» := compress_values(1, "a")
	numbers«: [2]int» := compress_values(1, 2)
	_ = x; _ = y; _ = mixed; _ = numbers
}
=== ravenls.json5
{"inlay_hints": {"declaration_types": true, "multiple_result_types": true}}
`)
}

@(test)
hints_of_compressed_values_take_every_value_in_half_typed_code :: proc(t: ^testing.T) {
	expect_hints(t, `
package game

Position :: struct { x: int, y: f32 }

two :: proc() -> (int, string) { return 1, "a" }

main :: proc(position: Position) {
	a«: struct {v0: int, v1: string}» := compress_values(two())
	b«: struct {v0: int, v1: f32}» := compress_values(**position)
	c := compress_values(missing(), 2)
	d := compress_values(
=== ravenls.json5
{"inlay_hints": {"declaration_types": true, "multiple_result_types": true}}
`)
}
