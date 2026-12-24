package integration_tests

import "core:testing"

@(test)
hints_name_the_types_and_parameters_of_core_and_vendor :: proc(t: ^testing.T) {
	expect_hints(t, `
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
`)
}
