package unit_tests

import "core:testing"

@(test)
generic_procedures_have_concrete_results :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

first :: proc(items: []$E) -> E { return items[0] }
pair :: proc(a: $A, b: $B) -> (B, A) { return b, a }
make_array :: proc($N: int, $T: typeid) -> [N * 2]T { return {} }
convert :: proc(items: $S/[]$E, $T: typeid) -> (S, map[E]T) { return items, nil }
map_all :: proc(items: []$E, transform: proc(E) -> $R) -> []R { return nil }

main :: proc() {
	<type: string|first([]string{"a"})|>
	b, a := pair(1, "x")
	<type: string|b|>; <type: int|a|>
	<type: [6]f32|make_array(3, f32)|>
	items: []rune
	same, table := convert(items, bool)
	<type: []rune|same|>; <type: map[rune]bool|table|>
	<type: []string|map_all([]int{1}, proc(x: int) -> string { return "" })|>
}
`)
}

@(test)
generic_records_are_instantiated :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Vector :: struct($T: typeid, $N: int) { data: [N]T, <def|count|>: int }
Result :: union($T: typeid) { T, Error }
Error :: enum { None, Bad }
List :: struct($T: typeid) { head: ^List(T), value: T }

push :: proc(vector: ^Vector($T, $N), value: T) -> [N]T { return vector.data }
last :: proc(vector: $V/Vector($T, $N)) -> (V, T) { return vector, vector.data[0] }

main :: proc() {
	v: Vector(f32, 3)
	<type: [3]f32|v.data|>
	v.<ref|count|> = 1
	<type: [3]f32|push(&v, 1)|>
	copied, value := last(v)
	<type: Vector($T=f32, $N=3)|copied|>; <type: f32|value|>
	r: Result(string)
	text, ok := r.(string)
	<type: string|text|>
	list: List(int)
	<type: int|list.head.head.value|>
	named: Vector(N = 2, T = bool)
	<type: [2]bool|named.data|>
}
`)
}

@(test)
generic_bodies_resolve_without_a_caller :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Vector :: struct($T: typeid, $N: int) { <def: data|data|>: [N]T }

sum :: proc(<def: vector|vector|>: Vector($<def: T|T|>, $N), extra: $E/[]T) -> (total: <ref: T|T|>) {
	for item in <ref: vector|vector|>.<ref: data|data|> {
		total += item
	}
	<type: $T|extra[0]|>
	return
}
`)
}

@(test)
defaults_and_locations_of_generic_procedures_resolve :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Handle :: struct { index: int }

create :: proc($T: typeid, count := 1, allocator := context.allocator, location := #caller_location) -> (^T, bool) #optional_ok {
	return nil, false
}

main :: proc() {
	h := create(Handle)
	<type: int|h.index|>
	i, ok := create(Handle, allocator = context.temp_allocator)
	<type: ^Handle|i|>
	list := make([dynamic]int, 3)
	<type: [dynamic]int|list|>
	table := make(map[string]Handle)
	<type: Handle|table["a"]|>
	fresh := new(Handle)
	<type: ^Handle|fresh|>
	copied := new_clone(Handle{1})
	<type: ^Handle|copied|>
}
`)
}

@(test)
generic_bodies_do_not_guess_what_only_a_caller_knows :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Small :: struct { <def|size|>: int }

grow :: proc(value: ^$T) {
	when T == Small {
		SIZE :: 1
	} else {
		SIZE :: 2
	}
	<kind: Constant|SIZE|>
	half := value.unknown - 1
	<type: unknown|half|>
}

ALIAS :: intrinsics.count_ones
import "base:intrinsics"
ones := <kind: Builtin|ALIAS|>(u8(1))
`)
}

@(test)
counts_only_a_caller_knows_stay_open :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

load :: proc(data: []u8, $WIDTH: int) -> [WIDTH]u8 { return {} }

sum :: proc(data: []u8, $WIDTH: int) -> int {
	first := load(data, WIDTH)
	<type: [$WIDTH]u8|first|>
	return 0
}

size :: proc(values: [$N]f32) -> int {
	return <type: untyped integer|N|>
}
`)
}

@(test)
a_generic_count_can_be_the_enum_of_an_enumerated_array :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { North, South }
last_index :: proc(values: [$E]$T) -> E { return max(E) }

main :: proc() {
	speeds: [Direction]f32
	<type: Direction|last_index(speeds)|>
}
`)
}

@(test)
surplus_arguments_of_a_generic_record_are_resolved :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Box :: struct($T: typeid) { value: T }
Named :: Box(int, <value: 3|SIZE|>, missing = <value: 3|SIZE|>, <type: untyped integer|1 + 2|>)
SIZE :: 3

main :: proc() {
	box: Box(int, <value: 3|SIZE|>)
	_ = <type: int|box.value|>
}
`)
}

@(test)
generic_structs_inside_procedures_know_their_parameters :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc() {
	Slot :: struct($Key, $Value: typeid) {
		<type: $Key|key|>: Key,
		value: Value,
	}
	Table :: struct($Key, $Value: typeid) {
		slots: []Slot(Key, Value),
	}
	first :: proc(table: ^$T/Table) {
		<type: []Slot($Key, $Value)|table.slots|>
		<type: $Key|table.slots[0].key|>
	}
	table: Table(string, int)
	<type: string|table.slots[0].key|>
	<type: int|table.slots[0].value|>
}
`)
}

@(test)
generic_structs_of_a_package_know_their_parameters :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Slot :: struct($Key, $Value: typeid) {
	<type: $Key|key|>: Key,
	value: Value,
}
Table :: struct($Key, $Value: typeid) {
	slots: []Slot(Key, Value),
}
first :: proc(table: ^$T/Table) {
	<type: []Slot($Key, $Value)|table.slots|>
	<type: $Key|table.slots[0].key|>
}
main :: proc() {
	table: Table(string, int)
	<type: string|table.slots[0].key|>
	<type: int|table.slots[0].value|>
}
`)
}
