package unit_tests

import "../../src/index"
import "core:fmt"
import "core:testing"

@(private = "file")
expect_types :: proc(t: ^testing.T, source: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, source, loc = loc)
	defer stop_index(indexed)
	lines := make([dynamic]string)
	for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE)) {
		append(&lines, fmt.tprintf("%s | %s", found.name, found.type))
	}
	expect_lines(t, lines[:], expected, loc)
}

@(test)
a_procedure_keeps_the_type_of_its_first_parameter :: proc(t: ^testing.T) {
	expect_types(t, `
package game

import "core:strings"
import text "core:strings"
import json "core:encoding/json"

nothing :: proc() {}
number :: proc(value: int, other: string) {}
bytes :: proc(value: []byte) {}
own :: proc(player: ^Player) {}
imported :: proc(builder: ^strings.Builder) {}
renamed :: proc(builder: ^text.Builder) {}
nested :: proc(value: json.Value) {}
unknown :: proc(value: nowhere.Thing) {}
many :: proc(values: ..any) {}
array :: proc(values: [3]f32) {}
named_length :: proc(values: [N]f32) {}
table :: proc(values: map[string][dynamic]Player) {}
pointers :: proc(values: [^]cstring) {}
grid :: proc(values: matrix[4, 4]f32) {}
set :: proc(values: bit_set[Direction; u8]) {}
callback :: proc(run: proc(a: int) -> int, data: rawptr) {}
layout :: proc(values: #soa[]Player) {}
lanes :: proc(values: #simd[4]f32) {}
inferred :: proc(count := 5) {}
truth :: proc(yes := true) {}
fraction :: proc(part := 0.5) {}
word :: proc(name := "a") {}
unclear :: proc(value := DEFAULT) {}
any_number :: proc(#any_int count: int) {}
instance :: proc(pool: ^Pool(int, 4)) {}
`, {
		`nothing | `,
		`number | int`,
		`bytes | []u8`,
		`own | ^"/work".Player`,
		`imported | ^"/odin/core/strings".Builder`,
		`renamed | ^"/odin/core/strings".Builder`,
		`nested | "/odin/core/encoding/json".Value`,
		`unknown | `,
		`many | any`,
		`array | [3]f32`,
		`named_length | [$]f32`,
		`table | map[string][dynamic]"/work".Player`,
		`pointers | [^]cstring`,
		`grid | matrix[4,4]f32`,
		`set | bit_set["/work".Direction]`,
		`callback | proc`,
		`layout | #soa[]"/work".Player`,
		`lanes | #simd[4]f32`,
		`inferred | int`,
		`truth | bool`,
		`fraction | f64`,
		`word | string`,
		`unclear | `,
		`any_number | #any_int`,
		`instance | ^"/work".Pool(int,4)`,
	})
}

@(test)
generic_parts_of_a_type_accept_anything :: proc(t: ^testing.T) {
	expect_types(t, `
package game

value :: proc(value: $T) {}
pointer :: proc(value: ^$T) {}
kind :: proc($T: typeid) {}
elements :: proc(values: $T/[]$E) {}
grown :: proc(values: ^$T/[dynamic]$E) {}
sized :: proc(values: [$N]$T) {}
later :: proc(first: T, second: $T) {}
named :: proc($T: typeid, values: []T) {}
pool :: proc(pool: ^$P/Pool($T, $N)) {}
table :: proc(values: $M/map[$K]$V) {}
`, {
		`value | $`,
		`pointer | ^$`,
		`kind | typeid`,
		`elements | []$`,
		`grown | ^[dynamic]$`,
		`sized | [$]$`,
		`later | $`,
		`named | typeid`,
		`pool | ^"/work".Pool($,$)`,
		`table | map[$]$`,
	})
}

@(test)
types_and_variables_keep_what_they_stand_for :: proc(t: ^testing.T) {
	expect_types(t, `
package game

import "core:strings"

Builder :: strings.Builder
Vector :: [2]f32
Color :: distinct [4]u8
Player :: struct { health: int }
Ints :: Pool(int)
player: ^Player
LIMIT : u8 : 5
COUNT :: 5
lives := 3
`, {
		`Builder | "/odin/core/strings".Builder`,
		`Vector | [2]f32`,
		`Color | [4]u8`,
		`Player | struct`,
		`Ints | "/work".Pool(int)`,
		`player | ^"/work".Player`,
		`LIMIT | u8`,
		`COUNT | `,
		`lives | int`,
	})
}
