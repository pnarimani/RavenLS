package unit_tests

import "core:testing"

@(test)
code_for_uefi_is_the_code_of_a_uefi_target :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== ravenls.json5
{"target": "uefi_amd64"}
=== main.odin
package game

when ODIN_OS == .UEFI {
	<def|LIMIT|> :: 1
} else {
	LIMIT :: 2
}

main :: proc() {
	_ = <ref|LIMIT|>
	_ = <ref|boot|>
}
=== boot_uefi.odin
package game

<def|boot|> :: 1
=== boot_windows.odin
package game

boot :: 2
`)
}

@(test)
the_new_names_of_the_compiler_are_known :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc() {
	<type: untyped bool|__ODIN_INTERNAL_BY_REFERENCE|>
}
`)
	expect_completions(t, "package game\n\nmain :: proc() {\n\tif ODIN_OS == .<|>\n}\n", {"UEFI", "Windows", "Freestanding"})
	expect_completions(t, "package game\n\nimport \"base:runtime\"\n\nmain :: proc() {\n\tc: runtime.Calling_Convention = .<|>\n}\n", {"COM", "Vector_Call"})
}

@(test)
the_com_calling_convention_is_offered_and_shown :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nRelease :: proc \"<|>\" (this: rawptr)\n", {"com", "contextless"})
	expect_resolution(t, `
package game

main :: proc(release: proc "com" (this: rawptr)) {
	<type: proc "com" (rawptr)|release|>
}
`)
}

@(test)
an_unrolled_loop_reads_like_a_plain_one :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc(values: []f32, <def|count|>: int) {
	#unroll(4) for &<def|value|>, <def|i|>, <def|lane|> in values {
		<type: f32|value|> = 0
		_ = <type: int|i|> + <type: int|lane|>
		_ = <ref|lane|>
	}
	#unroll(2, tail = .<type: Unroll_Tail|Unrolled|>) for x in 0 ..< <ref|count|> {
		_ = <type: int|x|>
	}
	<def|outer|>: #unroll for y in 0 ..< 3 {
		break <ref|outer|>
	}
	#unroll(<ref|count|>) for z in values {}
}
=== params.odin
package game

<def|unused|> :: 1
`)
}

@(test)
the_tail_of_an_unrolled_loop_is_completed :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nmain :: proc(values: []int) {\n\t#unroll(4, tail = .<|>) for v in values {}\n}\n", {"Loop", "Unrolled", "None"})
}

@(test)
constants_read_their_fields_and_elements :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Inner :: struct { x: int }
Shape :: struct { a, b: int, n: [3]int, inner: Inner }
FULL :: Shape{a = 3, inner = {x = 2}}
EMPTY :: Shape{}
ORDERED :: Shape{1, 2, {5, 6, 7}, {8}}
SPARSE :: [4]int{1 = 7, 3 = 9}
NESTED :: [2]Shape{1 = {a = 4}}
PLAIN :: [3]int{1, 2, 3}
RANGED :: [6]int{1 ..< 4 = 5}

main :: proc() {
	a := <value: 3|FULL.a|>
	b := <value: 0|EMPTY.a|>
	c := <value: 2|ORDERED.b|>
	d := <value: 6|ORDERED.n[1]|>
	e := <value: 2|FULL.inner.x|>
	f := <value: 7|SPARSE[1]|>
	g := <value: 0|SPARSE[0]|>
	h := <value: 4|NESTED[1].a|>
	i := <value: 2|PLAIN.y|>
	j := <value: 5|RANGED[3]|>
	k: <type: [3]int|[FULL.a]int|>
}
`)
}

@(test)
signatures_see_the_locals_of_the_procedure_around_them :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

x :: "outer"

main :: proc() {
	<def|n|>: i16
	<def|values|>: []struct{ value: int }
	a: proc(p: type_of(<ref|n|>))
	b := proc(p: type_of(<ref|values|>[0])) -> int { return <type: int|p.value|> }
	c: proc(p: [size_of(<ref|n|>)]int) -> type_of(<ref|n|>)
	<def|x|> := 1
	d: proc(p: type_of(<ref|x|>))
	e := proc(<def|x|>: f32) -> type_of(<ref|x|>) { return <ref|x|> }
	g: proc(cb: proc(p: type_of(<ref|n|>)))
	k :: proc(p: type_of(<nothing|n|>)) {}
}

around :: proc(<def|held|>: int) {
	f: proc(p: type_of(<ref|held|>))
	k :: proc(p: type_of(<nothing|held|>)) {}
}
`)
	expect_completions(t, "package game\n\nmain :: proc() {\n\tspeed: int\n\tf: proc(p: type_of(<|>))\n}\n", {"speed"})
	expect_rename(t, "size", `
 package game
 
 main :: proc() {
-	cou<|>nt: int
-	f: proc(p: type_of(count))
+	size: int
+	f: proc(p: type_of(size))
 }
 `)
}

@(test)
literals_set_the_fields_that_using_promotes :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Base :: struct { <def|id|>: int, name: string }
Middle :: struct { using base: Base, <def|level|>: int }
Entity :: struct { using m: Middle, tag: int }
Shared :: struct { using base: ^Base }

main :: proc() {
	e := Entity{<ref|id|> = 1, <ref|level|> = 2}
}
`)
	header :: "package game\n\nBase :: struct { id: int, name: string }\nEntity :: struct { using base: Base, tag: int }\nShared :: struct { using held: ^Base, own: int }\n\nmain :: proc() {\n\t"
	expect_completions(t, header + "e := Entity{<|>}\n}\n", {"id", "name", "tag", "base"})
	expect_completions(t, header + "e := Entity{id = 1, <|>}\n}\n", {"name", "tag"}, {"id", "base"})
	expect_completions(t, header + "e := Entity{base = {}, <|>}\n}\n", {"tag"}, {"id", "name", "base"})
	expect_completions(t, header + "s := Shared{<|>}\n}\n", {"own", "held"}, {"id", "name"})
}

@(test)
groups_tell_members_apart_by_how_their_parameters_bind :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

apart :: proc(a: $S, b: $T) -> int { return 0 }
alike :: proc(a: $T, b: T) -> string { return "" }
both :: proc{apart, alike}

main :: proc() {
	x := <type: int|both(1, "a")|>
}
`)
}

@(test)
loops_walk_large_and_pointed_to_bit_sets :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc() {
	large: bit_set[0 ..< 200; [4]u64]
	for v in large {
		_ = <type: int|v|>
	}
	pointed := &large
	for w in pointed {
		_ = <type: int|w|>
	}
}
`)
}

@(test)
types_made_by_calls_do_not_depend_on_their_order :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

Box :: struct($T: typeid) { value: T }
Held :: Box(^Holder)
Holder :: struct { held: ^Held }
Alias :: Box
Element :: intrinsics.type_elem_type([]Node)
Node :: struct { next: ^Element }

main :: proc(h: Holder, a: Alias(int), n: Node) {
	_ = <type: ^Holder|h.held.value|>
	_ = <type: int|a.value|>
	_ = <type: ^Node|n.next|>
}
`)
}

@(test)
subtypes_convert_through_a_chain_of_fields :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Base :: struct { id: int }
Middle :: struct { #subtype base: Base }
Held :: struct { #subtype held: ^Middle }
Leaf :: struct { #subtype middle: Middle }

of_base :: proc(b: Base) -> f32 { return 0 }
of_int :: proc(i: int) -> string { return "" }
pick :: proc{of_base, of_int}

main :: proc(leaf: Leaf, held: Held) {
	a := <type: f32|pick(leaf)|>
	b := <type: f32|pick(held)|>
}
`)
}

@(test)
literals_and_addresses_are_polymorphic_defaults :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Box :: struct { value: int }

made :: proc($T: typeid, v: T = {}) -> T { return v }
pointed :: proc(v: ^Box = &Box{}) -> ^Box { return v }
taken :: proc(v := &[2]int{1, 2}) -> [2]int { return v^ }

main :: proc() {
	_ = <type: Box|made(Box)|>
	_ = <type: ^Box|pointed()|>
	_ = <type: [2]int|taken()|>
}
`)
}

@(test)
an_unroll_is_offered_its_named_argument :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nmain :: proc() {\n\t#unroll(4, <|>) for x in 0 ..< 8 {}\n}\n", {"tail"})
}

@(test)
the_newest_syntax_is_formatted_like_the_old :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game
 
 main :: proc(values: []int) {
-#unroll( 4,tail=.Loop )for &v,i,lane in values {
-v=i+lane
-}
-f:proc "com"(x:type_of(values))
+	#unroll(4, tail=.Loop) for &v, i, lane in values {
+		v = i+lane
+	}
+	f: proc "com" (x: type_of(values))
 }
`)
}
