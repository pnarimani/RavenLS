package unit_tests

import "../../src/lsp"
import "../../src/text"
import "../probes/index_methods"
import "../testkit"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
LIBRARY :: `
=== geometry/geometry.odin
package geometry

Vector :: struct { x, y: f32 }
Entity :: struct { using position: Vector, name: string }
Handle :: distinct int

length :: proc(v: Vector) -> f32 { return v.x }
move :: proc(v: ^Vector, by: f32) {}
describe :: proc(e: ^Entity) -> string { return e.name }
release :: proc(h: Handle) {}
plain :: proc(h: int) {}
shout :: proc(text: string) -> string { return text }
repeat :: proc(text: string, count: int, separator := ",") -> string { return text }
total :: proc(values: []int) -> int { return 0 }
grow :: proc(values: ^[dynamic]int, by: int) {}
fill :: proc(values: ^[3]int) {}
largest :: proc(values: []$E) -> (result: E) where E != bool { return }
widen :: proc(value: $T) -> f64 where size_of(T) >= 0 { return 0 }
number :: proc(value: $T/[]$E) where E == int {}
swallow :: proc(value: $T) {}
rinse :: proc(value: ^$T) {}
drain :: proc{drain_anything, drain_text}
drain_anything :: proc(value: $T) {}
drain_text :: proc(value: string) {}
push :: proc(list: ^$T/[dynamic]$E, item: E) {}
forget :: proc(table: ^$T/map[$K]$V, key: K) {}
tally :: proc(table: $M/map[$K]$V) -> int { return 0 }
stringify_int :: proc(value: int) {}
stringify_text :: proc(value: string) {}
stringify :: proc{stringify_int, stringify_text}
@(private)
hidden :: proc(text: string) {}
@(private = "file")
hidden_in_file :: proc(text: string) {}
@(test)
tested :: proc(text: string) {}
@(deprecated = "gone")
old_shout :: proc(text: string) {}
=== program/program.odin
package main

launch :: proc(text: string) {}
`

@(private = "file")
expect_method :: proc(t: ^testing.T, accept, diff: string, snippets := false, editor := "", loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(diff)
	testing.expect_value(t, problem, "", loc = loc)
	before := testkit.render_project(change.before)
	client := testkit.start_indexed_server(t, strings.concatenate({before, LIBRARY[1:]}), support = {snippets = snippets}, editor = editor, loc = loc)
	defer testkit.stop_server(client, loc)
	expect_completion_edit(client, accept, diff, loc)
}

@(private = "file")
expect_offered :: proc(t: ^testing.T, body: string, includes: []string, excludes: []string = nil, header := "", editor := "", loc := #caller_location) {
	source := testkit.join_source("=== main.odin\npackage game\n\nimport \"geometry\"\n", header, "\nmain :: proc() {\n\t", body, "\n}\n", LIBRARY)
	client := testkit.start_indexed_server(t, source, editor = editor, loc = loc)
	defer testkit.stop_server(client, loc)
	expect_completions(client, source, includes, excludes, loc = loc)
}

@(test)
a_fake_method_wraps_the_value_and_adds_the_import :: proc(t: ^testing.T) {
	expect_method(t, "shout", `
=== main.odin
 package game

+import "geometry"
+
 main :: proc() {
 	name := "odin"
-	name.shou<|>
+	geometry.shout(name)
 }
`)
}

@(test)
a_fake_method_of_the_same_package_is_a_plain_call :: proc(t: ^testing.T) {
	expect_method(t, "greet", `
=== main.odin
 package game

 greet :: proc(name: string) {}

 main :: proc() {
 	name := "odin"
-	name.gre<|>
+	greet(name)
 }
`)
}

@(test)
the_cursor_goes_to_the_next_argument :: proc(t: ^testing.T) {
	expect_method(t, "repeat", `
=== main.odin
 package game

 import "geometry"

 main :: proc() {
-	x := "a".rep<|>
+	x := geometry.repeat("a", ${1:count})$0
 }
`, snippets = true)
	expect_method(t, "repeat", `
=== main.odin
 package game

 import "geometry"

 main :: proc() {
-	x := "a".rep<|>
+	x := geometry.repeat("a", )
 }
`)
}

@(test)
a_fake_method_adds_what_the_parameter_needs :: proc(t: ^testing.T) {
	expect_method(t, "move", `
=== main.odin
 package game

 import "geometry"

 main :: proc() {
 	v: geometry.Vector
-	v.mov<|>
+	geometry.move(&v, )
 }
`)
	expect_method(t, "length", `
=== main.odin
 package game

 import "geometry"

 main :: proc(v: ^geometry.Vector) {
-	x := v.len<|>
+	x := geometry.length(v^)
 }
`)
	expect_method(t, "total", `
=== main.odin
 package game

 import "geometry"

 main :: proc() {
 	values: [3]int
-	x := values.tot<|>
+	x := geometry.total(values[:])
 }
`)
	expect_method(t, "total", `
=== main.odin
 package game

 import "geometry"

 main :: proc(values: [dynamic]int) {
-	x := values.tot<|>
+	x := geometry.total(values[:])
 }
`)
	expect_method(t, "grow", `
=== main.odin
 package game

 import "geometry"

 main :: proc() {
 	values: [dynamic]int
-	values.gro<|>
+	geometry.grow(&values, )
 }
`)
	expect_method(t, "describe", `
=== main.odin
 package game

 import "geometry"

 main :: proc(items: []geometry.Entity) {
-	x := items[2].desc<|>
+	x := geometry.describe(&items[2])
 }
`)
}

@(test)
the_value_before_the_dot_may_be_any_expression :: proc(t: ^testing.T) {
	for code in ([]string{
		"name.sho<|>",
		"x := name.sho<|>",
		"x = name.sho<|>",
		"player.name.sho<|>",
		"players[2].name.sho<|>",
		"get_name().sho<|>",
		"(name + name).sho<|>",
		"\"text\".sho<|>",
		"pointer^.sho<|>",
		"if name.sho<|> == \"\" {\n\t}",
		"print(name.sho<|>)",
		"print(1, name.sho<|>)",
		"return name.sho<|>",
		"defer name.sho<|>",
		"values[\"a\"].sho<|>",
		"name.sho<|>\n\tprint()",
		"x := [1]string{name.sho<|>}",
	}) {
		expect_offered(t, code, {"shout"}, header = `
Player :: struct { name: string }
get_name :: proc() -> string { return "" }
print :: proc(args: ..any) {}
player: Player
players: []Player
name: string
pointer: ^string
x: string
values: map[string]string
`)
	}
}

@(test)
the_text_after_the_cursor_stays :: proc(t: ^testing.T) {
	expect_method(t, "shout", `
=== main.odin
 package game

 import "geometry"

 print :: proc(args: ..any) {}

 main :: proc(name: string) {
-	print(name.sho<|>, 2) // done
+	print(geometry.shout(name), 2) // done
 }
`)
	expect_method(t, "shout", `
=== main.odin
 package game

 import "geometry"

 main :: proc(name: string) {
-	x := name.sho<|>()
+	x := geometry.shout(name)
 }
`)
	expect_method(t, "repeat", `
=== main.odin
 package game

 import "geometry"

 main :: proc(name: string) {
-	x := name.repe<|>(3)
+	x := geometry.repeat(name, 3)
 }
`, snippets = true)
}

@(test)
empty_parentheses_take_the_cursor_when_more_arguments_are_needed :: proc(t: ^testing.T) {
	expect_method(t, "repeat", `
=== main.odin
 package game

 import "geometry"

 main :: proc(name: string) {
-	x := name.repe<|> ()
+	x := geometry.repeat(name, ${1:count})$0
 }
`, snippets = true)
}

@(test)
only_the_main_edit_reaches_behind_the_cursor :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {code, label, after: string} {
		{"x := name.repe<|>(3)", "repeat", "("},
		{"x := name.sho<|>()", "shout", "()"},
		{"x := name.sho<|> ( )", "shout", " ( )"},
		{"x := name.<|>(3)", "repeat", "("},
	}
	for c in cases {
		source := testkit.join_source("=== main.odin\npackage game\n\nimport \"geometry\"\n\nmain :: proc(name: string) {\n\t", c.code, "\n}\n", LIBRARY)
		files, _ := testkit.parse_project(source)
		client := testkit.start_indexed_server(t, source)
		defer testkit.stop_server(client)
		text, cursor := files[0].source.text, files[0].source.cursor.?
		position := testkit.position_in(client, text, cursor)
		params := lsp.Completion_Params{text_document = {testkit.uri_in(client, files[0].path)}, position = position}
		list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
		is_found := false
		for item in list.items {
			if item.label != c.label || item.detail == "" {
				continue
			}
			is_found = true
			edit, _ := item.text_edit.?
			testing.expectf(t, edit.range.end == testkit.position_in(client, text, cursor + len(c.after)), "%q: the main edit ends at %v", c.code, edit.range.end)
			for other in item.additional_text_edits {
				is_before := other.range.end.line < position.line || other.range.end.line == position.line && other.range.end.character <= position.character
				testing.expectf(t, is_before, "%q: %v is behind the cursor", c.code, other)
			}
		}
		testing.expectf(t, is_found, "%q: %q is not offered", c.code, c.label)
	}
}

@(test)
an_editor_that_keeps_the_text_behind_the_cursor_gets_no_method_before_a_parenthesis :: proc(t: ^testing.T) {
	expect_offered(t, "name: string\n\tname.sho<|>", {"shout"}, editor = "Neovim")
	expect_offered(t, "name: string\n\tname.sho<|>()", nil, {"shout"}, editor = "Neovim")
	expect_offered(t, "name: string\n\tname.repe<|> (3)", nil, {"repeat"}, editor = "Neovim")
}

@(test)
a_value_over_several_lines_is_wrapped_as_it_is :: proc(t: ^testing.T) {
	expect_method(t, "shout", `
=== main.odin
 package game

 import "geometry"

 join :: proc(a, b: string) -> string { return a }

 main :: proc(name: string) {
-	x := join(name,
-		name).sho<|>
+	x := geometry.shout(join(name,
+		name))
 }
`)
}

@(test)
columns_are_counted_after_text_that_is_not_ascii :: proc(t: ^testing.T) {
	expect_method(t, "shout", "\n=== main.odin\n package game\n \n import \"geometry\"\n \n main :: proc(name: string) {\n-\tgruß := \"𝄞ü\"; x := name.sho<|>\n+\tgruß := \"𝄞ü\"; x := geometry.shout(name)\n }\n")
}

@(test)
only_what_compiles_is_offered :: proc(t: ^testing.T) {
	expect_offered(t, "name: string\n\tname.<|>", {"shout", "repeat", "widen", "stringify"}, {"hidden", "hidden_in_file", "tested", "launch", "total", "largest", "release", "plain", "stringify_int"})
	expect_offered(t, "v: geometry.Vector\n\tv.<|>", {"length", "move"}, {"describe", "shout"})
	expect_offered(t, "e: geometry.Entity\n\te.<|>", {"describe", "length", "move"}, {"shout"})
	expect_offered(t, "h: geometry.Handle\n\th.<|>", {"release", "widen"}, {"plain", "stringify"})
	expect_offered(t, "i: int\n\ti.<|>", {"plain", "widen", "stringify"}, {"release", "shout"})
	expect_offered(t, "values: []int\n\tvalues.<|>", {"total", "largest", "number"}, {"grow", "fill", "shout"})
	expect_offered(t, "flags: []bool\n\tflags.<|>", {"widen"}, {"total", "largest", "number"})
	expect_offered(t, "get().<|>", {"widen"}, {"move", "fill"}, header = "get :: proc() -> (v: geometry.Vector) { return }\n")
	expect_offered(t, "pair().<|>", {}, {"widen", "plain"}, header = "pair :: proc() -> (int, int) { return 1, 2 }\n")
	expect_offered(t, "get().<|>", {"total"}, {"grow"}, header = "get :: proc() -> (v: [dynamic]int) { return }\n")
	expect_offered(t, "get().<|>", {"widen"}, {"total", "fill"}, header = "get :: proc() -> (v: [3]int) { return }\n")
	expect_offered(t, "values.<|>", {"widen"}, {"total", "grow", "fill"}, header = "values :: [3]int{1, 2, 3}\n")
}

@(test)
values_that_cannot_be_addressed_are_not_passed_by_pointer :: proc(t: ^testing.T) {
	sources := []string {
		"for v in vectors {\n\t\tv.<|>\n\t}",
		"for v, i in vectors {\n\t\tv.<|>\n\t}",
		"for _, v in table {\n\t\tv.<|>\n\t}",
		"switch v in shape {\n\tcase geometry.Vector: v.<|>\n\t}",
		"table[1].position.<|>",
		"make_entity().position.<|>",
		"constant.<|>",
	}
	for source in sources {
		expect_offered(t, source, {"length"}, {"move"}, header = `
Shape :: union { geometry.Vector }
constant :: geometry.Vector{1, 2}
vectors: []geometry.Vector
table: map[int]geometry.Entity
shape: Shape
make_entity :: proc() -> geometry.Entity { return {} }
`)
	}
	for source in ([]string{"parameter.<|>", "parameter.position.<|>"}) {
		expect_offered(t, "", {"length"}, {"move"}, header = testkit.join_source("test :: proc(parameter: geometry.Entity) {\n\t", source, "\n}\n"))
	}
}

@(test)
an_array_inside_a_map_cannot_be_sliced :: proc(t: ^testing.T) {
	header := `
Box :: struct { sizes: [3]int, next: ^Box, inner: struct { sizes: [3]int } }
boxes: map[string]Box
deep: map[string][2][2][3]int
grid: map[string][3]int
`
	expect_offered(t, "grid[\"a\"].<|>", {"widen", "fill"}, {"total"}, header = header)
	for source in ([]string{"deep[\"a\"][0][1].<|>", "boxes[\"a\"].sizes.<|>", "(boxes[\"a\"]).inner.sizes.<|>"}) {
		expect_offered(t, source, {"widen"}, {"total"}, header = header)
	}
	expect_offered(t, "boxes[\"a\"].next.sizes.<|>", {"total", "fill"}, header = header)
}

@(test)
distinct_containers_keep_their_methods :: proc(t: ^testing.T) {
	header := `
Names :: distinct [dynamic]string
Scores :: distinct map[string]int
`
	expect_offered(t, "names: Names\n\tnames.<|>", {"push"}, header = header)
	expect_offered(t, "scores: Scores\n\tscores.<|>", {"forget", "tally"}, header = header)
}

@(test)
procedures_that_take_anything_at_all_wait_for_their_whole_name :: proc(t: ^testing.T) {
	expect_offered(t, "i: int\n\ti.<|>", {"widen"}, {"swallow", "rinse"})
	expect_offered(t, "i: int\n\ti.swallo<|>", {}, {"swallow"})
	expect_offered(t, "i: int\n\ti.swallow<|>", {"swallow"})
	expect_offered(t, "i: int\n\ti.rinse<|>", {"rinse"})
	expect_offered(t, "name: string\n\tname.drai<|>", {"drain"})
	expect_offered(t, "i: int\n\ti.drai<|>", {}, {"drain"})
}

@(test)
a_method_of_the_typed_name_comes_before_a_longer_field :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

Player :: struct { health: int }
heal :: proc(player: ^Player) {}

main :: proc() {
	player: Player
	player.heal<|>
}
`
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_first_completions(client, source, {"heal", "health"})
}

@(test)
a_package_name_that_an_import_of_an_import_takes_is_left_out :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

import "util"

main :: proc(name: string) {
	name.<|>
}
=== util/util.odin
package util

import "../deep/geometry"

use :: proc() { geometry.twirl("") }
=== deep/geometry/geometry.odin
package geometry

twirl :: proc(text: string) {}
=== other/geometry/geometry.odin
package geometry

spin :: proc(text: string) {}
`
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"twirl"}, {"spin"})
}

@(test)
values_that_can_be_addressed_are_passed_by_pointer :: proc(t: ^testing.T) {
	sources := []string {
		"v: geometry.Vector\n\tv.<|>",
		"vectors[0].<|>",
		"for &v in vectors {\n\t\tv.<|>\n\t}",
		"for _, &v in table {\n\t\tv.<|>\n\t}",
		"switch &v in shape {\n\tcase geometry.Vector: v.<|>\n\t}",
		"table[1].<|>",
		"get_pointer().position.<|>",
		"geometry.Vector{1, 2}.<|>",
		"entity.position.<|>",
	}
	for source in sources {
		expect_offered(t, source, {"move"}, header = `
Shape :: union { geometry.Vector }
vectors: []geometry.Vector
table: map[int]geometry.Vector
shape: Shape
entity: geometry.Entity
get_pointer :: proc() -> ^geometry.Entity { return nil }
`)
	}
}

@(test)
nothing_is_offered_where_a_call_cannot_stand :: proc(t: ^testing.T) {
	for code in ([]string{
		"x := &name.<|>",
		"name.sho<|> = \"\"",
		"name.sho<|> += \"\"",
		"Y :: name.<|>",
		"Name.<|>",
		"x: name.<|>",
		"name->sho<|>",
		"when name.<|> == \"\" {}",
		"x: [name.<|>]int",
		"x: [dynamic; name.<|>]int",
		"@(static) x := name.sho<|>",
		"@(thread_local) x := name.sho<|>",
		"name.sho<|>, x = \"\", 1",
	}) {
		expect_offered(t, code, {}, {"shout", "widen"}, header = "Name :: distinct string\nname: string\n")
	}
}

@(test)
a_file_scope_value_is_not_called :: proc(t: ^testing.T) {
	expect_offered(t, "", {}, {"shout"}, header = "name: string\nother := name.sho<|>\n")
}

@(test)
procedures_without_a_context_offer_only_what_needs_none :: proc(t: ^testing.T) {
	expect_offered(t, "", {"bare"}, {"shout"}, header = `
bare :: proc "contextless" (text: string) {}
callback :: proc "c" (name: string) {
	name.<|>
}
`)
	expect_offered(t, "", {"bare", "shout"}, header = `
bare :: proc "contextless" (text: string) {}
callback :: proc "c" (name: string) {
	context = {}
	name.<|>
}
`)
}

@(test)
a_context_counts_only_where_it_is_given :: proc(t: ^testing.T) {
	without := []string{"// context = x\n\tname.<|>", "{\n\t\tcontext = {}\n\t}\n\tname.<|>", "x := \"context = \"\n\tname.<|>"}
	with := []string{"context = {}\n\t{\n\t\tname.<|>\n\t}", "when true {\n\t\tcontext = {}\n\t}\n\tname.<|>", "if true {\n\t\tcontext = {}\n\t\tname.<|>\n\t}"}
	for body in without {
		expect_offered(t, "", {"bare"}, {"shout"}, header = testkit.join_source("bare :: proc \"contextless\" (text: string) {}\ncallback :: proc \"c\" (name: string) {\n\t", body, "\n}\n"))
	}
	for body in with {
		expect_offered(t, "", {"bare", "shout"}, header = testkit.join_source("bare :: proc \"contextless\" (text: string) {}\ncallback :: proc \"c\" (name: string) {\n\t", body, "\n}\n"))
	}
}

@(test)
procedures_of_one_package_are_ordered_by_how_well_they_fit :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

V :: struct {}

a_by_address :: proc(v: ^V) {}
b_by_value :: proc(v: V) {}
when size_of(V) == 0 {
	c_under_a_condition :: proc(v: V) {}
}
d_always :: proc(v: V) {}
e_helper_proc :: proc(v: V) {}
f_helper :: proc(v: V) {}
@(deprecated = "gone")
g_gone :: proc(v: V) {}

main :: proc() {
	v: V
	v.<|>
}
`
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_first_completions(client, source, {"b_by_value", "d_always", "f_helper", "a_by_address", "c_under_a_condition", "e_helper_proc"})
	expect_completions(client, source, {"g_gone"})
}

@(test)
packages_that_are_rarely_imported_come_after_the_others :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

import "shapes"

main :: proc() {
	v: shapes.V
	v.<|>
}
=== shapes/shapes.odin
package shapes

V :: struct {}
=== examples/demo.odin
package examples

import "../shapes"

a_shown :: proc(v: shapes.V) {}
=== tools/tools.odin
package tools

import "../shapes"

z_used :: proc(v: shapes.V) {}
`
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_first_completions(client, source, {"z_used", "println"})
}

@(test)
a_parameter_that_takes_the_pointer_itself_comes_before_one_that_dereferences_it :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

import "counter"

a_local_int :: proc(n: int) {}

main :: proc(p: ^int) {
	p.<|>
}
=== counter/counter.odin
package counter

bump :: proc(n: ^int) {}
`
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_first_completions(client, source, {"bump", "a_local_int"})
}

@(test)
what_the_compiler_refuses_is_left_out :: proc(t: ^testing.T) {
	header := `
Bits :: bit_field u8 { low: int | 4 }
SIZE :: 3
bump :: proc(n: ^int) {}
stamp :: proc($n: int) {}
pair :: proc(v: ^[2]int) {}
takes_text :: proc(s: cstring) {}
head :: proc(v: ^[3]int) -> int { return v[0] }
`
	expect_offered(t, "y := 1\n\tz := 1 & y.<|>", {"widen"}, {"plain"}, header = header)
	expect_offered(t, "b: ^Bits\n\tb.low.<|>", {"plain"}, {"bump"}, header = header)
	expect_offered(t, "i: int\n\ti.<|>", {"plain", "bump"}, {"stamp"}, header = header)
	expect_offered(t, "SIZE.<|>", {"stamp"}, {"bump"}, header = header)
	expect_offered(t, "v: [3]int\n\tv.x.<|>", {"bump"}, header = header)
	expect_offered(t, "v: [3]int\n\tv.xy.<|>", {}, {"pair"}, header = header)
	expect_offered(t, "#unroll for v in ([2]geometry.Vector{}) {\n\t\tv.<|>\n\t}", {"length"}, {"move"}, header = header)
	expect_offered(t, "x := [3]int{1, 2, 3}.<|>", {"head"}, {"total"}, header = header)
	expect_offered(t, "\"abc\".<|>", {"shout", "takes_text"}, header = header)
}

@(test)
a_type_of_the_body_is_not_the_type_of_the_same_name_outside :: proc(t: ^testing.T) {
	header := `
V :: struct {}
of_package :: proc(v: V) {}
`
	expect_offered(t, "v: V\n\tv.<|>", {"of_package"}, header = header)
	expect_offered(t, "V :: struct { x: int }\n\tv: V\n\tv.<|>", {}, {"of_package"}, header = header)
}

@(test)
a_group_whose_members_name_the_next_argument_differently_leaves_it_unnamed :: proc(t: ^testing.T) {
	expect_method(t, "mix", `
=== main.odin
 package game

 V :: struct {}
 mix_amount :: proc(v: V, amount: int) {}
 mix_factor :: proc(v: V, factor: f32) {}
 mix :: proc{mix_amount, mix_factor}

 main :: proc() {
 	v: V
-	v.mi<|>
+	mix(v, $1)$0
 }
`, snippets = true)
}

@(test)
a_large_package_that_nothing_imports_is_loaded_only_for_a_whole_name :: proc(t: ^testing.T) {
	sources := []string {
		`
=== main.odin
package game

main :: proc() {
	v: int
	v.<|>
}
=== small/small.odin
package small

small_generic :: proc(v: $T) where size_of(T) > 0 {}
=== large/large.odin
package large

large_generic :: proc(v: $T) where size_of(T) > 0 {}

PADDING :: "`,
		strings.repeat("a", 500_000, context.temp_allocator),
		`"
`,
	}
	source := strings.concatenate(sources, context.temp_allocator)
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"small_generic"}, {"large_generic"})
	typed, _ := strings.replace(source, "v.<|>", "v.large_generic<|>", 1, context.temp_allocator)
	other := testkit.start_indexed_server(t, typed)
	defer testkit.stop_server(other)
	expect_completions(other, typed, {"large_generic"})
}

@(test)
a_vector_is_only_made_from_elements_that_fit_in_one :: proc(t: ^testing.T) {
	header := `
pack :: proc(v: $A/[$N]$E) -> #simd[N]E {
	return {}
}
`
	expect_offered(t, "v: [4]f32\n\tv.<|>", {"pack"}, header = header)
	expect_offered(t, "v: [3]f32\n\tv.<|>", {}, {"pack"}, header = header)
	expect_offered(t, "v: [4]rawptr\n\tv.<|>", {"pack"}, header = header)
	expect_offered(t, "v: [4]string\n\tv.<|>", {}, {"pack"}, header = header)
	expect_offered(t, "v: [4]u32le\n\tv.<|>", {}, {"pack"}, header = header)
}

@(test)
fields_come_first_and_the_declaring_package_next :: proc(t: ^testing.T) {
	source := testkit.join_source(`
=== main.odin
package game

import "geometry"
import "drawing"

outline :: proc(v: geometry.Vector) {}

main :: proc(v: geometry.Vector) {
	v.<|>
}
=== drawing/drawing.odin
package drawing

import "../geometry"

paint :: proc(v: geometry.Vector) {}
=== other/other.odin
package other

import "../geometry"

apply :: proc(v: geometry.Vector) {}
anything :: proc(value: any) {}
`, LIBRARY)
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_first_completions(client, source, {"x", "y", "length", "outline", "paint", "apply"})
}

@(test)
a_fake_method_is_labelled_with_its_signature :: proc(t: ^testing.T) {
	source := testkit.join_source("=== main.odin\npackage game\n\nmain :: proc(name: string) {\n\tname.<|>\n}\n", LIBRARY, "=== geometry/docs.odin\npackage geometry\n\n// Says it loudly.\nyell :: proc(text: string, times := 1) -> string { return text }\n")
	client := testkit.start_indexed_server(t, source, support = {label_details = true})
	defer testkit.stop_server(client)
	expect_completion_item(client, source, "yell", {kind = .Function, detail = "proc(text: string, times := 1) -> string", label_detail = "(text: string, times := 1) -> string", documentation = "Says it loudly."})
}

@(private = "file")
wait_for_symbol :: proc(client: ^testkit.Client, name: string) {
	for _ in 0 ..< 1000 {
		if found, _ := testkit.request_result(client, "test/findSymbols", index_methods.Text_Params{name}, []index_methods.Found_Symbol); len(found) > 0 {
			return
		}
		time.sleep(5 * time.Millisecond)
	}
}

@(test)
fake_methods_follow_unsaved_changes :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, "=== main.odin\npackage game\n\nmain :: proc(name: string) {\n\tname.<|>\n}\n")
	defer testkit.stop_server(client)
	testkit.type_in_editor(client, `
 package game
 
+fresh :: proc(s: string) {}
+
 main :: proc(name: string) {
 	name.
 }
`)
	wait_for_symbol(client, "fresh")
	expect_completions(client, "package game\n\nfresh :: proc(s: string) {}\n\nmain :: proc(name: string) {\n\tname.<|>\n}\n", includes = {"fresh"})
}

@(test)
builtins_are_offered_for_what_they_accept :: proc(t: ^testing.T) {
	expect_offered(t, "name: string\n\tname.<|>", {"len"}, {"cap", "abs"})
	expect_offered(t, "values: [3]int\n\tvalues.<|>", {"len"}, {"abs"})
	expect_offered(t, "count: int\n\tcount.<|>", {}, {"len"})
}

@(test)
a_package_of_the_same_name_as_a_library_does_not_hide_it :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

main :: proc() {
	strings.to_up<|>
}
=== tests/fixtures/strings/strings.odin
package strings

to_upper_case :: proc(s: string) {}
`
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_first_completions(client, source, {"to_upper", "to_upper_case"})
	expect_completion_edit(client, "to_upper", `
=== main.odin
 package game

+import "core:strings"
+
 main :: proc() {
-	strings.to_up<|>
+	strings.to_upper
 }
`)
}

@(private = "file")
SAME_NAMES :: `
=== tests/fixtures/strings/strings.odin
package strings

to_upper :: proc(s: string) {}
only_in_the_fixture :: proc(s: string) {}
`

@(private = "file")
expect_first :: proc(t: ^testing.T, accept, diff, library: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(diff)
	testing.expect_value(t, problem, "", loc = loc)
	before := testkit.render_project(change.before)
	client := testkit.start_indexed_server(t, strings.concatenate({before, library[1:]}), loc = loc)
	defer testkit.stop_server(client, loc)
	expect_completion_edit(client, accept, diff, loc)
}

@(test)
a_library_ranks_above_a_fixture_of_the_same_name :: proc(t: ^testing.T) {
	expect_first(t, "to_upper", `
=== main.odin
 package game
 
+import "core:strings"
+
 main :: proc() {
-	strings.to_up<|>
+	strings.to_upper
 }
`, SAME_NAMES)
	expect_first(t, "strings", `
=== main.odin
 package game
 
+import "core:strings"
+
 main :: proc() {
-	strin<|>
+	strings
 }
`, SAME_NAMES)
}

@(test)
a_nearby_package_ranks_above_the_library_of_the_same_name :: proc(t: ^testing.T) {
	expect_first(t, "to_upper", `
=== main.odin
 package game
 
+import "strings"
+
 main :: proc() {
-	strings.to_up<|>
+	strings.to_upper
 }
`, "\n=== strings/strings.odin\npackage strings\n\nto_upper :: proc(s: string) {}\n")
}

@(test)
an_import_under_another_name_is_the_only_one_that_counts :: proc(t: ^testing.T) {
	expect_first(t, "to_upper", `
=== main.odin
 package game
 
 import str "core:strings"
 
 main :: proc() {
-	strings.to_up<|>
+	str.to_upper
 }
`, SAME_NAMES)
	source := testkit.join_source("=== main.odin\npackage game\n\nimport str \"core:strings\"\n\nmain :: proc() {\n\tstrings.<|>\n}\n", SAME_NAMES)
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"to_upper", "contains"}, {"only_in_the_fixture"})
}

@(test)
a_builtin_that_the_package_declares_again_is_not_offered :: proc(t: ^testing.T) {
	for header in ([]string{"", "#+private\n"}) {
		source := testkit.join_source("=== main.odin\n", header, "package game\n\nshout :: proc(s: string) {}\n\nmain :: proc(name: string) {\n\tname.<|>\n}\n=== other.odin\npackage game\n\nlen :: proc(values: []int) -> int { return 0 }\n")
		client := testkit.start_indexed_server(t, source)
		defer testkit.stop_server(client)
		expect_completions(client, source, {"shout"}, {"len"})
	}
}

@(test)
names_that_share_a_type_are_separate_arguments :: proc(t: ^testing.T) {
	expect_method(t, "join", `
=== main.odin
 package game

 join :: proc(first, second: string) {}

 main :: proc(name: string) {
-	name.joi<|>
+	join(name, ${1:second})$0
 }
`, snippets = true)
}

@(test)
a_local_name_hides_the_builtin :: proc(t: ^testing.T) {
	source := testkit.join_source("=== main.odin\npackage game\n\nshout :: proc(s: string) {}\n\nmain :: proc(name: string) {\n\tlen := 3\n\tname.<|>\n}\n")
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"shout"}, {"len"})
}

@(test)
procedures_that_cannot_be_called_from_here_are_left_out :: proc(t: ^testing.T) {
	source := testkit.join_source("=== main.odin\npackage game\n\nshout :: proc(s: string) {}\n@(enable_target_feature = \"sse4.2\")\nfast :: proc(s: string) {}\n\nmain :: proc(name: string) {\n\tname.<|>\n}\n=== phone.odin\n#+build darwin:ios\npackage game\n\ntouch :: proc(s: string) {}\n=== other/game/game.odin\npackage game\n\ntwin :: proc(s: string) {}\n=== first/tools/tools.odin\npackage tools\n\nhammer :: proc(n: int) {}\n=== second/tools/tools.odin\npackage tools\n\nsaw :: proc(s: string) {}\n")
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"shout", "saw"}, {"fast", "touch", "twin"})
}

@(test)
a_package_that_shares_its_name_with_an_import_is_left_out :: proc(t: ^testing.T) {
	source := testkit.join_source("=== main.odin\npackage game\n\nimport \"first/tools\"\n\nmain :: proc(name: string) {\n\ttools.hammer(1)\n\tname.<|>\n}\n=== first/tools/tools.odin\npackage tools\n\nhammer :: proc(n: int) {}\nchisel :: proc(s: string) {}\n=== second/tools/tools.odin\npackage tools\n\nsaw :: proc(s: string) {}\n")
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"chisel"}, {"saw"})
}

@(test)
nothing_is_offered_for_a_value_of_an_unknown_parameter_type :: proc(t: ^testing.T) {
	for value in ([]string{"value", "same(value)"}) {
		source := testkit.join_source("=== main.odin\npackage game\n\nshout :: proc(s: string) {}\nanything :: proc(x: $T) {}\nsame :: proc(x: $T) -> T { return x }\n\ntry :: proc(value: $V) {\n\t", value, ".<|>\n}\n")
		client := testkit.start_indexed_server(t, source)
		defer testkit.stop_server(client)
		expect_completions(client, source, nil, {"shout", "anything", "same"})
	}
}

@(test)
an_inlined_procedure_is_not_offered_inside_itself :: proc(t: ^testing.T) {
	source := testkit.join_source("=== main.odin\npackage game\n\nshout :: proc(s: string) {}\n\nbounce :: #force_inline proc(name: string) {\n\tname.<|>\n}\n")
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"shout"}, {"bounce"})
}

@(test)
a_value_of_a_generic_type_only_goes_where_nothing_is_asked_of_it :: proc(t: ^testing.T) {
	for typed, i in ([]string{"", "anything"}) {
		source := testkit.join_source("=== main.odin\npackage game\n\nfloats :: proc(x: $T) where T == f32 {}\nanything :: proc(x: $T) {}\n\ntry :: proc(item: $P/^$T) {\n\titem.", typed, "<|>\n}\n")
		client := testkit.start_indexed_server(t, source)
		defer testkit.stop_server(client)
		if i == 0 {
			expect_completions(client, source, nil, {"floats"})
		} else {
			expect_completions(client, source, {"anything"})
		}
	}
}

@(test)
line_ends_and_a_byte_order_mark_stay_as_they_are :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	head :: "\ufeffpackage game\r\n\r\n"
	body :: "main :: proc(name: string) {\r\n\tif true {\r\n\t\t"
	asked := strings.concatenate({head, body, "name.shou\r\n\t}\r\n}\r\n"})
	files := []testkit.Project_File{{path = "main.odin", source = {text = asked}}, {path = "geometry/geometry.odin", source = {text = "package geometry\r\n\r\nshout :: proc(text: string) {}\r\n"}}}
	options := testkit.with_index(testkit.default_options())
	options.odin_root = testkit.fixture_root()
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.stop_server(client)
	testkit.wait_for_index(client)
	cursor := len(head) + len(body) + len("name.shou")
	params := lsp.Completion_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = testkit.position_in(client, asked, cursor)}
	list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
	for item in list.items {
		if item.label == "shout" {
			edits := make([dynamic]lsp.Text_Edit)
			append(&edits, item.text_edit.(lsp.Text_Edit))
			append(&edits, ..item.additional_text_edits)
			changed, _ := text.apply_edits(asked, edits[:], client.encoding)
			testing.expect_value(t, changed, strings.concatenate({head, "import \"geometry\"\r\n\r\n", body, "geometry.shout(name)\r\n\t}\r\n}\r\n"}))
			return
		}
	}
	testing.expect(t, false, "shout is not offered")
}

@(test)
a_syntax_error_elsewhere_hides_no_fake_method :: proc(t: ^testing.T) {
	source := testkit.join_source("=== main.odin\npackage game\n\nshout :: proc(s: string) {}\n\nbroken :: proc() {\n\tx := \n\ty := (1 +\n}\n\nmain :: proc(name: string) {\n\tname.<|>\n}\n")
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"shout"})
}

@(test)
without_an_index_fields_are_still_offered :: proc(t: ^testing.T) {
	source := testkit.join_source("=== main.odin\npackage game\n\nPlayer :: struct { health: int }\nheal :: proc(p: Player) {}\n\nmain :: proc(player: Player) {\n\tplayer.<|>\n}\n")
	options := testkit.default_options()
	options.odin_root = testkit.fixture_root()
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.stop_server(client)
	expect_completions(client, source, {"health"}, {"heal"})
}

@(test)
a_method_without_a_result_is_only_offered_as_a_statement :: proc(t: ^testing.T) {
	LOCALS :: "text: string; handle: geometry.Handle; values: [dynamic]int; "
	for body in ([]string{"x := text.<|>", "x := 1\n\tx, y := 2, text.<|>", "return text.<|>", "if text.<|>", "geometry.shout(text.<|>)", "x = text.<|>", "x := 1 if text.<|>"}) {
		expect_offered(t, testkit.join_source(LOCALS, body), {"shout"}, {"stringify", "drain", "swallow", "launch"})
	}
	expect_offered(t, testkit.join_source(LOCALS, "x := handle.<|>"), {}, {"release"})
	expect_offered(t, testkit.join_source(LOCALS, "x := values.<|>"), {"total"}, {"push", "grow"})
	for body in ([]string{"text.<|>", "defer text.<|>", "if true do text.<|>", "if true { text.<|> }", "switch 1 { case 1: text.<|> }", "x := 1\n\ttext.<|>\n\ty := 2"}) {
		expect_offered(t, testkit.join_source(LOCALS, body), {"shout", "stringify"})
	}
	expect_offered(t, testkit.join_source(LOCALS, "handle.<|>"), {"release"})
	expect_offered(t, testkit.join_source(LOCALS, "values.<|>"), {"push", "grow", "total"})
}

@(test)
a_method_that_never_returns_gives_no_value :: proc(t: ^testing.T) {
	HEADER :: "quit :: proc(text: string) -> ! { for {} }\nname :: proc(text: string, end := \")\") -> string { return text }\n"
	expect_offered(t, "text: string; x := text.<|>", {"name"}, {"quit"}, header = HEADER)
	expect_offered(t, "text: string; text.<|>", {"name", "quit"}, header = HEADER)
}
