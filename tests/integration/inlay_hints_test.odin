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
=== odinls.json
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
=== odinls.json
{"inlay_hints": {"enum_values": true, "constant_values": true}}
`)
}
