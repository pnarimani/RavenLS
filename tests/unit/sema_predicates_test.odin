package unit_tests

import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
Predicate :: struct {
	name:   string,
	yes, no: []string,
}

@(private = "file")
DECLARATIONS :: `package game

import "base:intrinsics"

Direction :: enum { North, South }
Entity :: struct { health: int }
Floats :: struct { x: f32 }
Named_Slice :: struct { items: []int }
Value :: union { int, string }
Packed :: bit_field u8 { low: u8 | 4 }
Box :: struct($T: typeid) { value: T }
`

@(test)
every_type_predicate_tells_types_apart :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	predicates := []Predicate {
		{"type_is_boolean", {"bool", "b32"}, {"int", "Direction"}},
		{"type_is_integer", {"int", "u32be", "rune"}, {"f32", "Direction", "Packed"}},
		{"type_is_rune", {"rune"}, {"i32"}},
		{"type_is_float", {"f16", "f64be"}, {"int", "complex64"}},
		{"type_is_complex", {"complex64"}, {"quaternion128", "f32"}},
		{"type_is_quaternion", {"quaternion128"}, {"complex64"}},
		{"type_is_typeid", {"typeid"}, {"any"}},
		{"type_is_any", {"any"}, {"typeid"}},
		{"type_is_string", {"string", "cstring", "string16", "cstring16"}, {"[]u8"}},
		{"type_is_string16", {"string16"}, {"string", "cstring16"}},
		{"type_is_cstring", {"cstring"}, {"string", "cstring16"}},
		{"type_is_cstring16", {"cstring16"}, {"string16", "cstring"}},
		{"type_is_endian_little", {"int", "u32le", "Direction", "^int"}, {"u32be", "[4]u8", "Entity"}},
		{"type_is_endian_big", {"u32be", "bit_set[Direction; u16be]"}, {"u32le", "int", "[4]u32be"}},
		{"type_is_endian_platform", {"int", "bit_set[Direction]", "rawptr"}, {"u32le", "u32be", "[]int"}},
		{"type_is_unsigned", {"u8", "uintptr"}, {"int", "Packed"}},
		{"type_is_numeric", {"int", "[4]f32", "Direction"}, {"bool", "#simd[4]f32", "Packed"}},
		{"type_is_ordered", {"int", "string", "^int"}, {"bool", "complex64"}},
		{"type_is_ordered_numeric", {"rune", "f32"}, {"string", "Packed"}},
		{"type_is_indexable", {"[]int", "[2]int", "string", "map[int]int", "[^]int"}, {"cstring", "#simd[4]f32", "Entity"}},
		{"type_is_sliceable", {"[]int", "[2]int", "string"}, {"map[int]int", "[Direction]int", "#simd[4]f32"}},
		{"type_is_comparable", {"int", "Entity", "Value", "[2]string"}, {"[]int", "Named_Slice", "union {[]int}", "any"}},
		{"type_is_valid_map_key", {"string", "Entity"}, {"[]int", "struct {}", "union {}"}},
		{"type_is_simple_compare", {"int", "Entity", "Maybe(int)", "[2]rune"}, {"f32", "string", "Floats", "Value"}},
		{"type_is_nearly_simple_compare", {"int", "f32", "Floats"}, {"string", "Value"}},
		{"type_is_dereferenceable", {"^int"}, {"[^]int", "rawptr"}},
		{"type_is_valid_matrix_elements", {"f32", "int", "complex64"}, {"quaternion128", "Direction", "bool"}},
		{"type_is_named", {"Entity", "int"}, {"^Entity", "struct {}"}},
		{"type_is_pointer", {"^int", "rawptr"}, {"[^]int", "int"}},
		{"type_is_multi_pointer", {"[^]int"}, {"^int"}},
		{"type_is_array", {"[2]int"}, {"[]int", "#simd[4]f32", "[Direction]int"}},
		{"type_is_enumerated_array", {"[Direction]int"}, {"[2]int"}},
		{"type_is_slice", {"[]int"}, {"[dynamic]int", "string"}},
		{"type_is_dynamic_array", {"[dynamic]int"}, {"[]int", "[dynamic; 4]int"}},
		{"type_is_fixed_capacity_dynamic_array", {"[dynamic; 4]int"}, {"[dynamic]int"}},
		{"type_is_map", {"map[int]int"}, {"[]int"}},
		{"type_is_struct", {"Entity", "struct {}"}, {"Value", "Packed"}},
		{"type_is_union", {"Value", "Maybe(int)"}, {"Entity"}},
		{"type_is_enum", {"Direction"}, {"int"}},
		{"type_is_proc", {"proc()"}, {"rawptr"}},
		{"type_is_bit_set", {"bit_set[Direction]"}, {"Direction", "Packed"}},
		{"type_is_bit_field", {"Packed"}, {"bit_set[Direction]", "Entity"}},
		{"type_is_simd_vector", {"#simd[4]f32"}, {"[4]f32"}},
		{"type_is_matrix", {"matrix[2, 2]f32"}, {"[2][2]f32"}},
		{"type_has_nil", {"^int", "Value", "[]int", "rawptr"}, {"int", "Entity", "string"}},
		{"type_is_internally_pointer_like", {"^int", "[^]int", "proc()", "rawptr", "cstring", "cstring16"}, {"uintptr", "[]int"}},
		{"type_is_specialized_polymorphic_record", {"Box(int)"}, {"Entity"}},
		{"type_is_unspecialized_polymorphic_record", {}, {"Box(int)", "Entity"}},
	}
	code := strings.builder_make()
	strings.write_string(&code, DECLARATIONS)
	strings.write_string(&code, "\nmain :: proc() {\n")
	for predicate in predicates {
		for type in predicate.yes {
			fmt.sbprintf(&code, "\t_ = <value: true|intrinsics.%s(%s)|>\n", predicate.name, type)
		}
		for type in predicate.no {
			fmt.sbprintf(&code, "\t_ = <value: false|intrinsics.%s(%s)|>\n", predicate.name, type)
		}
	}
	strings.write_string(&code, "}\n")
	testkit.expect_resolution(t, strings.to_string(code))
}

@(test)
predicates_with_two_arguments_compare_them :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

Box :: struct($T: typeid) { value: T }
Pair :: struct($T: typeid) { a, b: T }
Entity :: struct { health: int }
Player :: struct { using entity: Entity, name: string }
Value :: union { int, string }

main :: proc() {
	<value: true|intrinsics.type_is_specialization_of(Box(int), Box)|>
	<value: false|intrinsics.type_is_specialization_of(Box(int), Pair)|>
	<value: false|intrinsics.type_is_specialization_of(Entity, Box)|>
	<value: true|intrinsics.type_is_variant_of(Value, string)|>
	<value: false|intrinsics.type_is_variant_of(Value, bool)|>
	<value: true|intrinsics.type_has_field(Entity, "health")|>
	<value: false|intrinsics.type_has_field(Entity, "name")|>
	<value: true|intrinsics.type_is_subtype_of(Player, Entity)|>
	<value: true|intrinsics.type_is_subtype_of(Entity, Entity)|>
	<value: false|intrinsics.type_is_subtype_of(Entity, Player)|>
	<value: 1|intrinsics.type_variant_index_of(Value, string)|>
}
`)
}
