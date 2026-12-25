package unit_tests

import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
Place :: struct {
	key, plain, hinted: string,
}

@(private = "file")
PLACES := [?]Place {
	{"parameter_names", "move(count, count)", "move(«distance:»count, «other:»count)"},
	{"literal_parameter_names", "move(1, -2)", "move(«distance:»1, «other:»-2)"},
	{"declaration_types", "a := find()", "a«: int» := find()"},
	{"multiple_result_types", "b, c := pair()", "b«: int», c«: int» := pair()"},
	{"loop_types", "for item in list {}", "for item«: string» in list {}"},
	{"return_names", "return 1, true", "return «total =»1, «found =»true"},
	{"enum_values", "Red,", "Red«= 0»,"},
	{"constant_values", "SIZE :: WIDTH * 2", "SIZE :: WIDTH * 2«= 8»"},
}

@(private = "file")
EVERY_PLACE :: `=== main.odin
package main

move :: proc(distance: int, other: int) {}

find :: proc() -> int {
	return 0
}

pair :: proc() -> (int, int) {
	return 1, 2
}

named :: proc() -> (total: int, found: bool) {
	@return_names@
}

Color :: enum {
	@enum_values@
}

WIDTH :: 4

@constant_values@

step :: proc(count: int, list: []string) {
	@parameter_names@
	@literal_parameter_names@
	@declaration_types@
	@multiple_result_types@
	@loop_types@
}
`

@(private = "file")
code_showing :: proc(shown: [len(PLACES)]bool, config: string) -> string {
	code := EVERY_PLACE
	for place, i in PLACES {
		key := fmt.tprintf("@%s@", place.key)
		code, _ = strings.replace(code, key, place.hinted if shown[i] else place.plain, 1, context.temp_allocator)
	}
	if config == "" {
		return code
	}
	return strings.concatenate({code, "=== ravenls.json\n", config, "\n"}, context.temp_allocator)
}

@(private = "file")
switches :: proc(wanted: [len(PLACES)]bool) -> string {
	written := strings.builder_make(context.temp_allocator)
	strings.write_string(&written, `{"inlay_hints": {`)
	for place, i in PLACES {
		fmt.sbprintf(&written, "%s%q: %v", ", " if i > 0 else "", place.key, wanted[i])
	}
	strings.write_string(&written, "}}")
	return strings.to_string(written)
}

@(test)
each_hint_place_can_be_the_only_one_on :: proc(t: ^testing.T) {
	for _, i in PLACES {
		wanted: [len(PLACES)]bool
		wanted[i] = true
		expect_hints(t, code_showing(wanted, switches(wanted)))
	}
}

@(test)
each_hint_place_can_be_switched_off_alone :: proc(t: ^testing.T) {
	for _, i in PLACES {
		wanted: [len(PLACES)]bool = true
		wanted[i] = false
		expect_hints(t, code_showing(wanted, switches(wanted)))
	}
}

@(test)
without_configuration_only_parameter_names_show :: proc(t: ^testing.T) {
	expect_hints(t, code_showing({0 = true, 1 = true, 2 ..< len(PLACES) = false}, ""))
}

@(test)
every_hint_place_can_be_switched_off :: proc(t: ^testing.T) {
	nothing: [len(PLACES)]bool
	expect_hints(t, code_showing(nothing, switches(nothing)))
}

@(private = "file")
RETURN_NAMES_ON :: `
=== ravenls.json
{"inlay_hints": {"return_names": true, "parameter_names": false, "literal_parameter_names": false}}
`

@(test)
return_values_are_named_like_the_results :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Tally :: struct {
	total: int,
	found: bool,
}

Result :: struct {}

pair :: proc() -> (total: int, found: bool) {
	return «total =»3, «found =»true
}

said :: proc(tally: Tally) -> (total: int, found: bool) {
	return tally.total, tally.found
}

typed :: proc(value: Result) -> (result: Result, found: bool) {
	return value, «found =»true
}

grouped :: proc() -> (low, high: int) {
	return «low =»1, «high =»2
}

lone :: proc(x: int) -> (total: int) {
	return x
}

lone_constant :: proc() -> (found: bool) {
	return «found =»false
}

forwards :: proc() -> (first: int, second: bool) {
	return pair()
}

bare :: proc() -> (total: int) {
	return
}

unnamed :: proc() -> (int, bool) {
	return 1, false
}

written :: proc() -> (total: int, found: bool) {
	return total = 1, found = true
}

nested :: proc() -> (a: int, b: int) {
	inner :: proc() -> (c: int, d: int) {
		return «c =»1, «d =»2
	}
	plain := proc() -> (int, int) {
		return 1, 2
	}
	return «a =»3, «b =»4
}
` + RETURN_NAMES_ON)
}

@(test)
a_hinted_return_value_leads_to_its_result :: proc(t: ^testing.T) {
	expect_hint_target(t, `
package main

pair :: proc() -> (<def|total|>: int, _: int) {
	return 1, 2
}
` + RETURN_NAMES_ON, "total")
}

@(test)
unfinished_returns_are_not_named :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

pair :: proc() -> (total: int, found: bool) {
	return 1,
}

more :: proc() -> (total: int, found: bool) {
	return 1, true, 2
}

unknown :: proc() -> (total: int, found: bool) {
	return missing()
}
` + RETURN_NAMES_ON)
}

@(private = "file")
ENUM_VALUES_ON :: `
=== ravenls.json
{"inlay_hints": {"enum_values": true}}
`

@(test)
enum_members_without_a_written_value_show_theirs :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Color :: enum {
	Red«= 0»,
	Green«= 1»,
	Blue = 10,
	Cyan«= 11»,
}

Flag :: enum u8 {
	Low = 1 << 2,
	High«= 5»,
}

Side :: distinct enum { Left«= 0», Right«= 1» }

Holder :: struct {
	kind: enum { First«= 0», Second«= 1» },
}

step :: proc() {
	Local :: enum { Here«= 0», There«= 1» }
}
` + ENUM_VALUES_ON)
}

@(test)
enum_members_after_an_unknown_value_show_none :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Broken :: enum {
	A = missing,
	B,
	C,
	D = 4,
	E«= 5»,
}

Unfinished :: enum {
	F«= 0»,
	G =
}
` + ENUM_VALUES_ON)
}

@(private = "file")
CONSTANT_VALUES_ON :: `
=== ravenls.json
{"inlay_hints": {"constant_values": true}}
`

@(test)
computed_constants_show_their_value :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

WIDTH :: 64
NAME :: "game"
OFFSET :: -2
ON :: true
GROUPED :: (5)
WRITTEN :: f32(1)
CAST :: cast(f32)1

SIZE :: WIDTH * 4«= 256»
OTHER :: NAME«= "game"»
BIG :: WIDTH > 32«= true»
SHIFTED :: 1 << 10«= 1024»
HALF : f32 : WIDTH / 2.0«= 32»

A, B :: WIDTH + 1«= 65», 2

step :: proc() {
	LOCAL :: WIDTH - 1«= 63»
	count := WIDTH + 1
}
` + CONSTANT_VALUES_ON)
}

@(test)
constants_without_a_plain_value_show_none :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Side :: enum {
	Left,
	Right,
}

Sides :: bit_set[Side]

Point :: struct {
	x, y: int,
}

Number :: int
Alias :: Number
FIRST :: Side.Left
NEXT :: FIRST
BOTH :: Sides{.Left, .Right}
ORIGIN :: Point{0, 0}
COPY :: ORIGIN
MISSING :: absent * 2
BROKEN :: 1 +
` + CONSTANT_VALUES_ON)
}

@(test)
long_constants_are_cut_and_kept_in_the_tooltip :: proc(t: ^testing.T) {
	expect_hint_detail(t, `
package main

GREETING :: "a greeting that goes on for much longer than fits"

COPY :: GREETING
` + CONSTANT_VALUES_ON, `= "a greeting that goes on for mu…`, `"a greeting that goes on for much longer than fits"`)
}

@(test)
value_hints_stand_apart_from_the_name_and_have_no_kind :: proc(t: ^testing.T) {
	expect_hint_style(t, `
package main

Color :: enum {
	Red,
}
` + ENUM_VALUES_ON, nil, true, false)
	expect_hint_style(t, `
package main

pair :: proc() -> (found: bool) {
	return true
}
` + RETURN_NAMES_ON, .Parameter, false, true)
}

@(test)
calls_with_an_optional_second_result_count_once_in_a_list :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

maybe :: proc() -> (int, bool) #optional_ok {
	return 1, true
}

two :: proc(amount: int, fits: bool) {}

pair :: proc() -> (total: int, found: bool) {
	return «total =»maybe(), «found =»true
}

step :: proc() {
	two(«amount:»maybe(), «fits:»false)
}
` + RETURN_NAMES_AND_PARAMETERS)
}

@(private = "file")
RETURN_NAMES_AND_PARAMETERS :: `
=== ravenls.json
{"inlay_hints": {"return_names": true}}
`
