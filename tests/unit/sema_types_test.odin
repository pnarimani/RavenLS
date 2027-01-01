package unit_tests

import "core:strings"
import "core:testing"

@(test)
literals_and_untyped_constants_get_their_default_type :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

HALF :: 0.5

main :: proc() {
	a := 1; <type: int|a|>
	b := 1.5; <type: f64|b|>
	c := 'x'; <type: rune|c|>
	d := "text"; <type: string|d|>
	e := true; <type: bool|e|>
	f := 2i; <type: complex128|f|>
	g := 2 * HALF; <type: f64|g|>
	h := i32(1) + 2; <type: i32|h|>
	i := 1 if e else 2.5; <type: f64|i|>
	j := !e || a > 3; <type: bool|j|>
	k := a << 2; <type: int|k|>
	<type: untyped float|HALF|>
}
`)
}

@(test)
constants_are_folded :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

SIZE :: 4 * (1 << 3)
MASK: u8 : 0xff ~ 0x0f
NAME :: "od" + "in"
Flag :: enum u8 { A = 3, B, C = 10, D }

main :: proc() {
	<value: 32|SIZE|>
	<value: 240|MASK|>
	<value: 4|Flag.B|>
	<value: 11|Flag.D|>
	<value: true|SIZE > 30|>
	data: [SIZE / 2]byte
	<type: [16]u8|data|>
	<value: 16|len(data)|>
	<value: 12|size_of(struct { a: int, b: i32 }) - 4|>
}
`)
}

@(test)
every_way_to_write_a_type_is_understood :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { North, South }
Celsius :: distinct f32
Alias :: map[string]^Celsius
Callback :: proc(x: int, rest: ..string) -> (n: int, ok: bool)
Bits :: bit_field u16 { low: u8 | 4, high: int | 12 }

main :: proc() {
	a: [4]int; <type: [4]int|a|>
	b: []^int; <type: []^int|b|>
	c: [dynamic]string; <type: [dynamic]string|c|>
	d: [dynamic; 8]u8; <type: [dynamic; 8]u8|d|>
	e: Alias; <type: map[string]^Celsius|e|>
	f: [^]u8; <type: [^]u8|f|>
	g: matrix[2, 3]f32; <type: matrix[2, 3]f32|g|>
	h: [Direction]int; <type: [Direction]int|h|>
	i: bit_set[Direction; u8]; <type: bit_set[Direction; u8]|i|>
	j: bit_set[0 ..< 8]; <type: bit_set[0..=7]|j|>
	k: #simd[4]f32; <type: #simd[4]f32|k|>
	l: #soa[]Bits; <type: #soa[]Bits|l|>
	m: Callback; <type: Callback|m|>
	n: struct { x: int }; <type: struct {x: int}|n|>
	o: union #no_nil { int, bool }; <type: union #no_nil {int, bool}|o|>
	p: Maybe(int); <type: Maybe($T=int)|p|>
	q: proc "c" (int) -> bool; <type: proc "cdecl" (int) -> bool|q|>
	r: Bits; <type: int|r.high|>
	s: any; <type: rawptr|s.data|>
}
`)
}

@(test)
pointers_are_followed_automatically :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Node :: struct { next: ^Node, values: [4]int }

main :: proc(node: ^Node) {
	<type: ^Node|node.next.next|>
	<type: int|node.values[0]|>
	<type: Node|node^|>
	<type: ^int|&node.values[1]|>
	<type: []int|node.values[1:]|>
	array := &node.values
	<type: int|array[2]|>
}
`)
}

@(test)
indexing_and_slicing_give_the_element_types :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { North, South }
Entity :: struct { health: int, name: string }

main :: proc() {
	text := "abc"
	<type: u8|text[0]|>
	<type: string|text[1:]|>
	raw: [^]int
	<type: []int|raw[0:3]|>
	<type: [^]int|raw[2:]|>
	names: [Direction]string
	<type: string|names[.North]|>
	m: matrix[2, 3]f32
	<type: f32|m[0, 1]|>
	<type: [2]f32|m[1]|>
	entities: #soa[8]Entity
	<type: int|entities[0].health|>
	<type: [8]string|entities.name|>
	<type: #soa[]Entity|entities[1:3]|>
	<type: #soa ^#soa[8]Entity|&entities[2]|>
	list: [dynamic; 4]Entity
	<type: string|list[0].name|>
}
`)
}

@(test)
swizzling_gives_a_shorter_array :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Vector :: distinct [4]f32

main :: proc(v: Vector) {
	<type: f32|v.x|>
	<type: [2]f32|v.zy|>
	<type: Vector|v.bgra|>
}
`)
}

@(test)
multiple_results_are_unpacked :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

split :: proc() -> (left: int, right: string) { return 1, "a" }
find :: proc() -> (value: f32, ok: bool) #optional_ok { return 1, true }

main :: proc() {
	a, b := split()
	<type: int|a|>; <type: string|b|>
	c := find(); <type: f32|c|>
	d, ok := find(); <type: bool|ok|>
	table: map[string]int
	e := table["a"]; <type: int|e|>
	f, found := table["a"]; <type: bool|found|>
	g, h, i := split(), 2.5
	<type: f64|i|>
}
`)
}

@(test)
or_expressions_drop_the_success_value :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Error :: enum { None, Bad }
read :: proc() -> (int, Error) { return 1, .None }
parse :: proc() -> (left: int, right: string, error: Error) { return }

run :: proc() -> Error {
	a := read() or_return; <type: int|a|>
	b, c := parse() or_return; <type: string|c|>
	table: map[string]f32
	d := table["a"] or_else 3; <type: f32|d|>
	for {
		e := read() or_break; <type: int|e|>
		f := read() or_continue; <type: int|f|>
	}
	return .None
}
`)
}

@(test)
type_assertions_and_type_switches_narrow_unions :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Circle :: struct { <def|radius|>: f32 }
Square :: struct { side: f32 }
Shape :: union { Circle, ^Square }

main :: proc(shape: Shape, maybe: Maybe(int), anything: any) {
	circle, ok := shape.(Circle)
	<type: Circle|circle|>; <type: bool|ok|>
	number := maybe.?; <type: int|number|>
	text := anything.(string) or_else ""; <type: string|text|>
	switch found in shape {
	case Circle:
		found.<ref|radius|> = 1
	case ^Square:
		<type: ^Square|found|>
	case:
		<type: Shape|found|>
	}
	switch &found in anything {
	case int, bool:
		<type: any|found|>
	case f32:
		<type: f32|found|>
	}
}
`)
}

@(test)
loops_give_types_for_everything_that_can_be_iterated :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { North, South }
Iterator :: struct { index: int }
next :: proc(iterator: ^Iterator) -> (value: f32, index: int, ok: bool) { return }

main :: proc() {
	for a in 0 ..< i32(3) { <type: i32|a|> }
	for b, i in "text" { <type: rune|b|>; <type: int|i|> }
	for key, value in (map[string]f32{}) { <type: string|key|>; <type: f32|value|> }
	for c in Direction { <type: Direction|c|> }
	names: [Direction]string
	for &d, direction in names { <type: string|d|>; <type: Direction|direction|> }
	set: bit_set[Direction]
	for e in set { <type: Direction|e|> }
	list: [dynamic]int
	for &f in &list { <type: int|f|> }
	iterator: Iterator
	for g, index in next(&iterator) { <type: f32|g|>; <type: int|index|> }
	#reverse for h in ([]u8{1}) { <type: u8|h|> }
	for j := 0; j < 3; j += 1 { <type: int|j|> }
	#unroll for k in 0 ..< 3 { <type: int|k|> }
}
`)
}

@(test)
loops_over_calls_tell_iterators_from_optional_results :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "core:strings"

Problem :: enum { None, Missing }
next :: proc(index: ^int) -> (value: f32, ok: bool) #optional_ok { return }
names :: proc() -> (all: []string, problem: Problem) #optional_allocator_error { return }

main :: proc() {
	index: int
	for a in next(&index) { <type: f32|a|> }
	for b in names() { <type: string|b|> }
	for c, i in strings.split_lines("text") { <type: string|c|>; <type: int|i|> }
	table: map[string][]u8
	for d in table["a"] { <type: u8|d|> }
}
`)
}

@(test)
implicit_selectors_follow_the_expected_type :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { <def|North|>, South }
Entity :: struct { facing: Direction }
turn :: proc(direction: Direction, set: bit_set[Direction] = {}) -> Direction {
	return .<ref|North|>
}

main :: proc() {
	a: Direction = .<ref|North|>
	a = .<ref|North|>
	b := Entity{facing = .<ref|North|>}
	c := Entity{.<ref|North|>}
	d := bit_set[Direction]{.<ref|North|>}
	e := [Direction]int{.<ref|North|> = 1, .South = 2}
	turn(.<ref|North|>)
	turn(direction = .<ref|North|>, set = {.<ref|North|>})
	if a == .<ref|North|> {}
	if .<ref|North|> in d {}
	d += {.<ref|North|>}
	switch a { case .<ref|North|>: case .South: }
	f := e[.<ref|North|>]
	g := a if f > 0 else .<ref|North|>
	h: Maybe(Direction) = .<ref|North|>
	i := [2]Direction{0 = .<ref|North|>}
	j := map[Direction]int{.<ref|North|> = 2}
}
`)
}

@(test)
struct_literals_resolve_their_fields :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Point :: struct { <def|x|>, y: int }
Line :: struct { start, end: Point }

main :: proc() {
	a := Point{<ref|x|> = 1}
	b := Line{start = {<ref|x|> = 2}, end = {3, 4}}
	c := []Point{{<ref|x|> = 1}, {<ref|x|> = 2}}
	d := &Point{<ref|x|> = 2}
	<type: ^Point|d|>
	_ = <type: [2]Point|[?]Point{{1, 2}, {3, 4}}|>
}
`)
}

@(test)
context_has_the_fields_of_the_runtime :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc() {
	allocator := context.allocator
	<type: Allocator|allocator|>
	<type: rawptr|context.user_ptr|>
}
`)
}

@(test)
builtin_procedures_have_the_right_results :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

Entity :: struct { health: i32, name: string }

main :: proc(numbers: []f32, entity: Entity) {
	<type: f32|min(numbers[0], 2)|>
	<type: f32|max(f32)|>
	<type: i32|abs(entity.health)|>
	<type: i32|clamp(entity.health, 0, 10)|>
	<type: [^]f32|raw_data(numbers)|>
	<type: typeid|typeid_of(int)|>
	<type: ^Type_Info|type_info_of(int)|>
	<type: complex64|complex(numbers[0], 2)|>
	<type: f32|real(complex(numbers[0], 2))|>
	<type: [2]f32|swizzle([4]f32{}, 1, 0)|>
	health, name := expand_values(entity)
	<type: string|name|>
	copy_of_entity: type_of(entity)
	<type: Entity|copy_of_entity|>
	sum, overflowed := intrinsics.overflow_add(entity.health, 1)
	<type: i32|sum|>; <type: bool|overflowed|>
	<type: i32|intrinsics.atomic_load(&copy_of_entity.health)|>
	<value: 24|size_of(Entity)|>
	<value: 8|offset_of(Entity, name)|>
	<value: true|intrinsics.type_is_struct(Entity)|>
}
`)
}

@(test)
double_star_expands_the_values_of_a_record_or_array :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Position :: struct { x: int, y: f32 }

main :: proc(position: Position, values: [2]string) {
	x, y := **position
	<type: int|x|>
	<type: f32|y|>
	first, second := **values
	<type: string|first|>
	<type: string|second|>
}
`)
}

@(test)
compress_values_makes_an_array_for_one_type_and_a_struct_for_many :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Pair :: struct { first: int, second: string }
My_Int :: distinct int

main :: proc() {
	numbers := compress_values(1, 2, 3)
	<type: [3]int|numbers|>
	names := compress_values("a", "b")
	<type: [2]string|names|>
	typed := compress_values(i64(1), i64(2))
	<type: [2]i64|typed|>
	mine := compress_values(My_Int(1), My_Int(2))
	<type: [2]My_Int|mine|>
	mixed := compress_values(1, "a")
	<type: struct {v0: int, v1: string}|mixed|>
	<type: int|mixed.v0|>
	<type: string|mixed.v1|>
	untyped_and_typed := compress_values(int(1), 2)
	<type: struct {v0: int, v1: int}|untyped_and_typed|>
	one := compress_values(1)
	<type: int|one|>
	chosen: Pair = compress_values(1, "a")
	<type: Pair|chosen|>
}
`)
}

@(test)
compress_values_takes_every_value_of_its_arguments :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Position :: struct { x: int, y: f32 }
Same :: struct { x, y: int }
Single :: struct { x: int }

two :: proc() -> (int, string) { return 1, "a" }
pair :: proc() -> (int, int) { return 1, 2 }
chosen :: proc() -> (int, bool) #optional_ok { return 1, true }

main :: proc(position: Position, same: Same, single: Single, count: int, values: [2]int) {
	a := compress_values(two())
	<type: struct {v0: int, v1: string}|a|>
	b := compress_values(**position)
	<type: struct {v0: int, v1: f32}|b|>
	c := compress_values(**position, 3)
	<type: struct {v0: int, v1: f32, v2: int}|c|>
	d := compress_values(pair())
	<type: struct {v0: int, v1: int}|d|>
	e := compress_values(**same, count)
	<type: struct {v0: int, v1: int, v2: int}|e|>
	f := compress_values(count, **same)
	<type: [3]int|f|>
	g := compress_values(**values)
	<type: struct {v0: int, v1: int}|g|>
	h := compress_values("a", pair())
	<type: struct {v0: string, v1: int, v2: int}|h|>
	i := compress_values(**single, count)
	<type: [2]int|i|>
	j := compress_values(**single)
	<type: int|j|>
	k := compress_values(chosen())
	<type: int|k|>
	l := compress_values((pair()))
	<type: struct {v0: int, v1: int}|l|>
}
`)
}

@(test)
matrices_multiply_to_matrices :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc(a: matrix[2, 3]f32, b: matrix[3, 4]f32, v: [3]f32) {
	<type: matrix[2, 4]f32|a * b|>
	<type: matrix[2, 1]f32|a * v|>
	<type: matrix[2, 3]f32|a * 2|>
	<type: [3]f32|2 * v|>
}
`)
}

@(test)
method_calls_pass_the_receiver :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Table :: struct { count: proc(self: ^Table, extra: int) -> f32 }

@(objc_class = "NSWindow")
Window :: struct { using _: struct {} }

@(objc_type = Window, objc_name = "title")
<def|Window_title|> :: proc(self: ^Window) -> string { return "" }

main :: proc(table: ^Table, window: ^Window) {
	<type: f32|table->count(1)|>
	<type: string|window-><ref|title|>()|>
}
`)
}

@(test)
methods_are_found_by_receiver_in_every_file_of_the_package :: proc(t: ^testing.T) {
	other_target := "linux, js" if ODIN_OS == .Windows else "windows, js"
	source, _ := strings.replace_all(`
=== main.odin
package game

@(objc_class = "NSWindow")
Window :: struct { using _: struct {} }

@(objc_class = "NSMenu")
Menu :: struct { using _: struct {} }

@(objc_type = Menu, objc_name = "title")
Menu_title :: proc(self: ^Menu) -> int { return 0 }

main :: proc(window: ^Window, menu: ^Menu) {
	<type: string|window-><ref|title|>()|>
	<type: int|menu->title()|>
	<type: f32|window->width()|>
}
=== title_elsewhere.odin
#+build OTHER_TARGET
package game

@(objc_type = Window, objc_name = "title")
Window_title_elsewhere :: proc(self: ^Window) -> rawptr { return nil }
=== window.odin
package game

@(objc_type = Window, objc_name = "title")
<def|Window_title|> :: proc(self: ^Window) -> string { return "" }

@(objc_type = Window, objc_name = "width")
Window_width :: proc(self: ^Window) -> f32 { return 0 }
`, "OTHER_TARGET", other_target, context.temp_allocator)
	expect_resolution(t, source)
}

@(test)
dynamic_arrays_and_maps_know_their_allocator :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc(list: [dynamic]int, table: ^map[string]int) {
	<type: Allocator|list.allocator|>
	<type: Allocator|table.allocator|>
}
`)
}

@(test)
any_exposes_its_pointer_and_type :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc(value: any, others: []any) {
	<type: rawptr|value.data|>
	<type: typeid|others[0].id|>
	value.<kind: Field|data|>
}
`)
}

@(test)
lengths_of_constants_stay_untyped :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

SIZE :: <type: untyped integer|len("abc")|>
values: [4]int
COUNT :: <type: untyped integer|len(values)|>
list: []int
count := <type: int|len(list)|>
`)
}

@(test)
structs_are_written_with_their_alignment :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expect_resolution(t, `
package game

value: struct #align 16 { a: int }
main :: proc() {
	<type: struct #align 16 {a: int}|value|>
}
`)
}

@(test)
quaternions_have_a_vector_part :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc(turn: quaternion128) {
	<type: [3]f32|turn.xyz|>
	<type: unknown|turn.xy|>
}
`)
}

@(test)
bit_sets_give_access_to_the_values_of_their_enum :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Flag :: enum { <def|FAST|>, SLOW }
Flags :: bit_set[Flag]
first := <type: Flag|Flags.<ref|FAST|>|>
`)
}

@(test)
matrices_remember_their_order :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc(rows: #row_major matrix[4, 4]f32, columns: #column_major matrix[4, 4]f32) {
	<type: #row_major matrix[4, 4]f32|rows|>
	<type: matrix[4, 4]f32|columns|>
}
`)
}

@(test)
objective_c_constructors_return_the_receiver :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

@(objc_class = "NSObject")
Object :: struct { using _: intrinsics.objc_object }

@(objc_class = "NSString")
String :: struct { using _: Object }

@(objc_type = String, objc_name = "alloc", objc_is_class_method = true)
String_alloc :: proc() -> ^String { return nil }

@(objc_type = Object, objc_name = "init")
<def|Object_init|> :: proc(self: ^Object) -> intrinsics.objc_instancetype { return nil }

main :: proc() {
	<type: ^String|String.alloc()-><ref|init|>()|>
}
`)
}

@(test)
merged_unions_hold_the_variants_of_both :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

First :: union { int }
Both :: intrinsics.type_merge(First, union { string })

main :: proc(value: Both) {
	<type: union {int, string}|value|>
	text := value.(string)
	<type: string|text|>
}
`)
}

@(test)
constant_bit_sets_have_a_value :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Side :: enum { LEFT = 3, RIGHT, BACK = 7 }
Sides :: bit_set[Side]
ONE :: Sides{.LEFT}
TWO :: Sides{.RIGHT, .BACK}
main :: proc() {
	<value: 1|ONE|>
	<value: 18|TWO|>
	<value: 19|ONE + TWO|>
	<value: 18|ONE + TWO - ONE|>
	<value: 18|~ONE|>
	<value: 1|ONE & (ONE | TWO)|>
	<value: true|Side.LEFT in ONE|>
	<value: true|Side.LEFT not_in TWO|>
	<value: true|ONE <= ONE + TWO|>
	<value: false|ONE == TWO|>
	letters := <value: 6|bit_set['A' ..= 'F']{'B', 'C'}|>
	none := <value: 0|Sides{}|>
	stored := <value: 24|bit_set[Side; u8]{.LEFT, .RIGHT}|>
	written := <value: 24|transmute(u8)bit_set[Side; u8]{.LEFT, .RIGHT}|>
}
`)
}

@(test)
constants_can_hold_text_and_structures :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

START :: "ab"
WHOLE :: START + "cd"
Point :: struct { x, y: int }
ORIGIN :: Point{1, 2}

main :: proc() {
	<value: "abcd"|WHOLE|>
	<value: Point{1, 2}|ORIGIN|>
}
`)
}

@(test)
features_of_the_processor_follow_the_target :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== ravenls.json5
{"target": "linux_amd64"}
=== main.odin
package game

import "base:intrinsics"

main :: proc() {
	<value: true|intrinsics.has_target_feature("sse2")|>
	<value: false|intrinsics.has_target_feature("avx2")|>
	<value: false|intrinsics.has_target_feature("neon")|>
	<value: true|intrinsics.atomic_type_is_lock_free(u64)|>
	<value: false|intrinsics.atomic_type_is_lock_free([3]u64)|>
}
`)
}

@(test)
casts_keep_the_value_of_constants :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Code :: enum i32 { A = 4, B = auto_cast (Level.HIGH | 8) }
Level :: enum { HIGH = 2 }

main :: proc() {
	code := <value: 10|Code.B|>
	small := <value: 255|transmute(u8)i8(-1)|>
	whole := <value: 3|cast(int)3.0|>
}
`)
}

@(test)
integers_are_as_wide_as_a_pointer_of_the_target :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== ravenls.json5
{"target": "js_wasm32"}
=== main.odin
package game

main :: proc() {
	mask := <value: 2147483647|~(uint(1) << 31)|>
	small := <value: 4294967295|max(uint)|>
}
`)
}

@(test)
builtin_numbers_take_the_type_of_their_typed_arguments :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

Number :: distinct f32
one := f32(1)
half := f16(1)
number: Number
short := i16(1)

main :: proc() {
	a := complex(1, f32(2)); <type: complex128|a|>
	b := complex(1, one); <type: complex64|b|>
	c := complex(half, 2); <type: complex32|c|>
	d := complex(number, 2); <type: complex64|d|>
	e := quaternion(w = f32(1), x = 2, y = 3, z = 4); <type: quaternion256|e|>
	f := quaternion(w = one, x = 2, y = 3, z = 4); <type: quaternion128|f|>
	g := quaternion(w = 1, x = 2, y = 3, z = one); <type: quaternion128|g|>
	h := quaternion(real = half, imag = 2, jmag = 3, kmag = 4); <type: quaternion64|h|>
	i, _ := intrinsics.overflow_add(1, i32(2)); <type: i32|i|>
	j, _ := intrinsics.overflow_sub(1, short); <type: i16|j|>
	k, _ := intrinsics.overflow_mul(u8(1), 2); <type: u8|k|>
	l := intrinsics.saturating_add(1, short); <type: i16|l|>
	m := clamp(1, 2, one); <type: f32|m|>
	n := min(1, 2, short); <type: i16|n|>
}
`)
}

@(test)
products_of_matrices_and_vectors_have_the_shape_of_a_matrix :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc() {
	wide: matrix[3, 4]f32
	small: matrix[2, 3]f32
	square: matrix[4, 4]f32
	rows: #row_major matrix[3, 4]f32
	three: [3]f32
	four: [4]f32
	<type: matrix[2, 4]f32|small * wide|>
	<type: matrix[3, 1]f32|wide * four|>
	<type: matrix[1, 4]f32|three * wide|>
	<type: #row_major matrix[3, 1]f32|rows * four|>
	<type: [4]f32|square * four|>
	<type: [4]f32|four * square|>
}
`)
}

@(test)
pointers_into_struct_of_arrays_reach_the_fields_of_an_element :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Entity :: struct { <def: health|health|>: int, position: [3]f32 }

main :: proc(slice: #soa[]Entity) {
	entities: #soa[dynamic]Entity
	fixed: #soa[4]Entity
	first := &entities[0]
	<type: #soa ^#soa[dynamic]Entity|first|>
	first.<ref: health|health|> = 1
	<type: [3]f32|first.position|>
	<type: Entity|first^|>
	(&fixed[1]).<ref: health|health|> = 2
	<type: [3]f32|(&slice[1]).position|>
}
`)
}

@(test)
values_of_a_distinct_enum_have_the_distinct_type :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Protocol :: enum { <def: inet|INET|>, INET6 }
Address :: distinct Protocol

main :: proc(address: Address) {
	first := Address.<ref: inet|INET|>; <type: Address|first|>
	second: Address = <type: Address|.INET|>
	switch address {
	case <type: Address|.<ref: inet|INET|>|>:
	}
}
`)
}
