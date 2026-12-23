package integration_tests

import "../../src/workspace"
import "../semantics"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file", rodata)
TYPES := []string {
	"bool", "b32", "int", "u8", "i128", "i32le", "u32be", "uint", "uintptr", "rune", "f16", "f64", "f32be", "complex64", "quaternion128",
	"string", "string16", "cstring", "cstring16", "rawptr", "typeid", "any",
	"^int", "[^]u8", "[4]f32", "[4]string", "[2][3]int", "[Direction]int", "[]u8", "[dynamic]int", "[dynamic; 8]int", "map[string]int",
	"#simd[4]f32", "#simd[4]u32", "matrix[2, 3]f32", "bit_set[Direction]", "bit_set[0 ..< 9; u16be]", "proc(a: int) -> bool", "proc \"c\" ()",
	"Direction", "Colour", "Number", "Alias", "Empty", "Entity", "Floats", "Slices", "Child", "Pointers", "Value", "Maybe(int)", "Handles", "Packed", "Box(int)", "Pair(int, 3)",
	"#soa^#soa[]Entity", "[4]Direction", "[2]Entity", "^Entity", "[]Entity",
	"struct {a: int}", "enum {A, B}", "union {int, f32}", "distinct [3]int",
	"[0]int", "union {}", "[4]Empty", "union {^int}", "Maybe(f32)", "Maybe(string)", "[2]quaternion128", "[2]Packed", "bit_set[0 ..< 9]", "enum u16be {A}",
	"[2]cstring", "[Direction]f32", "[Direction]string", "struct {a: any}", "struct {a: [2]u8, b: f32}", "union #no_nil {[]int}", "matrix[2, 2]i32", "[2]any", "^[]int", "#simd[2]rune",
}

@(private = "file", rodata)
PREDICATES := []string {
	"boolean", "integer", "rune", "float", "complex", "quaternion", "typeid", "any", "string", "string16", "cstring", "cstring16",
	"endian_little", "endian_big", "endian_platform", "unsigned", "numeric", "ordered", "ordered_numeric", "indexable", "sliceable", "comparable",
	"valid_map_key", "simple_compare", "nearly_simple_compare", "dereferenceable", "valid_matrix_elements", "named", "pointer", "multi_pointer",
	"array", "enumerated_array", "slice", "dynamic_array", "fixed_capacity_dynamic_array", "map", "struct", "union", "enum", "proc", "bit_set",
	"bit_field", "simd_vector", "matrix", "internally_pointer_like", "specialized_polymorphic_record", "unspecialized_polymorphic_record",
}

@(private = "file")
DECLARATIONS :: `package predicates

import "base:intrinsics"

Direction :: enum { North, South }
Colour :: enum u8 { Red = 3, Blue }
Number :: distinct int
Alias :: int
Empty :: struct {}
Entity :: struct { health: int, facing: Direction }
Floats :: struct { x, y: f32 }
Slices :: struct { items: []int }
Child :: struct { using parent: Entity, age: int }
Pointers :: struct { next: ^Pointers, run: proc() }
Value :: union { int, string }
Handles :: union #no_nil { u8, u16 }
Packed :: bit_field u8 { low: u8 | 4, high: u8 | 4 }
Box :: struct($T: typeid) { value: T }
Pair :: struct($T: typeid, $N: int) { values: [N]T }
`

@(test)
type_predicates_agree_with_the_compiler :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := strings.builder_make()
	strings.write_string(&code, DECLARATIONS)
	for type, i in TYPES {
		fmt.sbprintf(&code, "T%d :: %s\n", i, type)
		for predicate in PREDICATES {
			fmt.sbprintf(&code, "%s_%d :: intrinsics.type_is_%s(%s)\n", predicate, i, predicate, type)
		}
		fmt.sbprintf(&code, "has_nil_%d :: intrinsics.type_has_nil(%s)\n", i, type)
		for other in ([]string{"Box", "Pair"}) {
			fmt.sbprintf(&code, "made_of_%s_%d :: intrinsics.type_is_specialization_of(%s, %s)\n", other, i, type, other)
		}
	}
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.write_file(directory, workspace.CONFIG_NAME, fmt.tprintf(`{{"odin_root": %q}}`, ODIN_ROOT))
	testkit.write_file(directory, "main.odin", strings.to_string(code))
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	report := semantics.compare_package(resolver, "predicates", resolver.directory)
	testing.expectf(t, report.problem == "", "the compiler refuses: %s", report.problem)
	testing.expect(t, report.counts.names > len(TYPES) * len(PREDICATES))
	for difference in report.differences {
		if difference.aspect != .Value {
			continue
		}
		testing.expectf(t, false, "%v", difference)
	}
}
