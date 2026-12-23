package integration_tests

import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
LAYOUTS :: `
=== main.odin
package layouts

import "core:fmt"
import "core:reflect"

Level :: enum u8 { Low = 2, High = 9 }
Small :: struct { x: u8, y: u32 }
Either :: union #shared_nil { ^int, cstring }

Plain :: struct { a: u8, b: u64, c: u8, d: u16 }
Packed :: struct #packed { a: u8, b: u64, c: u16 }
Raw :: struct #raw_union { a: u8, b: u64, c: [3]u16 }
Aligned :: struct #align(32) { a: u8, b: int }
Tight :: struct #max_field_align(4) { a: u8, b: u64, c: u8 }
Loose :: struct #min_field_align(4) { a: u8, b: u8, c: u16 }
Unions :: struct { a: Maybe(^int), b: Maybe(int), c: Either, d: union { [3]u8 }, e: union { u8, u16 }, f: union {}, g: u8 }
Aligned_Union :: struct { a: u8, b: union #align(16) { int, u8 }, c: union #no_nil { int, u8 } }
Library :: struct { a: [dynamic]int, b: map[int]int, c: string, d: any, e: typeid, f: cstring, g: rawptr, h: [^]int, i: []u8, j: string16 }
Numbers :: struct { a: u8, b: complex64, c: quaternion128, d: u128, e: f16, f: rune, g: b32, h: i32be, i: uintptr }
Vectors :: struct { a: u8, b: #simd[4]f32, c: matrix[4, 4]f32, d: u8, e: matrix[2, 2]f32, f: matrix[3, 3]f32, g: matrix[2, 3]f64, h: u8, i: #row_major matrix[2, 4]f32, j: u8, k: matrix[2, 4]f32 }
Structures :: struct { a: u8, b: #soa[4]Small, c: #soa[]Small, d: #soa[dynamic]Small, e: u8 }
Sets :: struct { a: bit_set[0 ..< 20], b: bit_set[Level], c: bit_set[Level; u64], d: #sparse[Level]u16, e: bit_field u16 { x: u8 | 3 }, f: u8 }
Capacities :: struct { a: u8, b: [dynamic; 5]u16, c: [dynamic; 3]u8, d: [dynamic; 1]u128, e: struct {}, f: u8 }
Codes :: struct { a: u8, b: proc(), c: Level, d: [5]Small, e: Pool(u16, 3), f: u8 }
Pool :: struct($T: typeid, $N: int) { items: [N]T, count: u8 }

show :: proc($T: typeid) {
	fmt.printf("%v %d %d", typeid_of(T), size_of(T), align_of(T))
	for field in reflect.struct_fields_zipped(T) {
		fmt.printf(" %s@%d", field.name, field.offset)
	}
	fmt.println()
}

main :: proc() {
	show(Plain)
	show(Packed)
	show(Raw)
	show(Aligned)
	show(Tight)
	show(Loose)
	show(Unions)
	show(Aligned_Union)
	show(Library)
	show(Numbers)
	show(Vectors)
	show(Structures)
	show(Sets)
	show(Capacities)
	show(Codes)
}
`

@(test)
layouts_agree_with_the_compiler :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(LAYOUTS)
	testing.expect_value(t, problem, "")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	program := testkit.path_in(directory, "layouts.bin")
	state, output, errors, _ := os.process_exec({command = {"odin", "run", directory, strings.concatenate({"-out:", program})}}, context.allocator)
	if !testing.expectf(t, state.success, "the compiler refused the program: %s", string(errors)) {
		return
	}

	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	session := &resolver.session
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
	compared := 0
	for line in strings.split_lines(strings.trim_space(string(output))) {
		name := line[:strings.index_byte(line, ' ')]
		symbol := sema.symbol_at(session, file, strings.index(file.text, fmt.tprintf("\n%s :: ", name)) + 1)
		type := sema.type_of(session, symbol)
		layout, is_known := sema.layout_of_type(session, type)
		testing.expectf(t, is_known, "%s has no layout", name)
		actual := strings.builder_make()
		fmt.sbprintf(&actual, "%s %d %d", name, layout.size, layout.alignment)
		for field in sema.layouts_of_fields(session, type) {
			fmt.sbprintf(&actual, " %s@%d", field.symbol.name, field.offset)
		}
		testing.expect_value(t, strings.to_string(actual), line)
		compared += 1
	}
	testing.expect_value(t, compared, 15)
}

@(private = "file", rodata)
TARGETS := []string{"linux_i386", "windows_i386", "linux_amd64", "darwin_amd64", "linux_arm64", "linux_arm32", "linux_riscv64", "js_wasm32", "js_wasm64p32"}

@(private = "file")
LAYOUTS_PER_TARGET :: `
=== main.odin
package layouts

Level :: enum u64 { Low, High }
Small :: struct { x: u8, y: u32 }
Flags :: bit_field u64 { x: u8 | 3 }

Scalars :: struct { a: u8, b: u64, c: u8, d: u128, e: u8, f: complex64, g: u8, h: complex128, i: u8, j: quaternion256, k: u8, l: f64be, m: b64 }
Words :: struct { a: u8, b: int, c: u8, d: uintptr, e: u8, f: rawptr, g: u8, h: cstring16, i: u8, j: proc(), k: u8, l: [^]u8 }
Library :: struct { a: u8, b: string, c: u8, d: any, e: u8, f: typeid, g: u8, h: []u8, i: u8, j: [dynamic]u8, k: u8, l: map[int]u8 }
Columns :: struct { a: u8, b: #soa^#soa[]Small, c: u8, d: #soa[]Small, e: u8, f: #soa[dynamic]Small, g: u8, h: #soa[4]Small, i: u8, j: #soa[dynamic; 3]Small }
Vectors :: struct { a: u8, b: #simd[2]u8, c: u8, d: #simd[4]f32, e: u8, f: #simd[8]f32, g: u8, h: #simd[64]f32 }
Matrices :: struct { a: u8, b: matrix[4, 4]f32, c: u8, d: matrix[1, 1]f64, e: u8, f: matrix[3, 1]f64, g: u8, h: matrix[3, 3]f32, i: u8, j: matrix[2, 1]complex64 }
Unions :: struct { a: u8, b: union { f32, [5]u16 }, c: u8, d: union { u64 }, e: u8, f: union { cstring16 }, g: u8, h: union { any, int }, i: u8, j: union { u128, u8 }, k: u8, l: union { [3]u8, [7]u8 } }
Sets :: struct { a: u8, b: bit_set[0 ..< 40], c: u8, d: bit_set[0 ..< 100], e: u8, f: bit_set[0 ..< 4; u64], g: u8, h: bit_set[0 ..< 4; u128], i: u8, j: Level, k: u8, l: Flags }
Capacities :: struct { a: u8, b: [dynamic; 5]u16, c: u8, d: [dynamic; 1]u128 }
Raised :: struct #align(32) { a: u8, b: u64 }
Lowered :: struct #align(2) { a: u8, b: u64, c: u8 }
Lowered_Union :: struct { a: u8, b: union #align(2) { u64, u8 } }
Limited :: struct #max_field_align(4) { a: u8, b: u64 }
`

@(test)
layouts_agree_with_the_compiler_on_every_architecture :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(LAYOUTS_PER_TARGET)
	testing.expect_value(t, problem, "")
	for target in TARGETS {
		directory := testkit.create_directory(files)
		defer testkit.remove_directory(directory)
		testkit.configure_odin_root(directory, ODIN_ROOT, fmt.tprintf(`"target": %q`, target))
		expect_layouts_of_compiler(t, directory, target)
	}
}

@(private = "file")
Exported :: struct {
	entities: []struct {
		name:   string,
		kind:   string,
		size:   i64,
		align:  i64,
		offset: int,
		fields: []struct {
			name:   string,
			offset: i64,
		},
	},
}

@(private = "file")
expect_layouts_of_compiler :: proc(t: ^testing.T, directory, target: string) {
	export := testkit.path_in(directory, "semantics.json")
	command := []string {
		"odin",
		"check",
		directory,
		"-no-entry-point",
		strings.concatenate({"-target:", target}),
		"-export-semantics:json",
		strings.concatenate({"-export-semantics-file:", export}),
	}
	state, _, errors, _ := os.process_exec({command = command}, context.allocator)
	if !testing.expectf(t, state.success, "the compiler refused the package: %s", string(errors)) {
		return
	}
	data, _ := os.read_entire_file(export, context.allocator)
	exported: Exported
	testing.expect_value(t, json.unmarshal(data, &exported), nil)

	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	session := &resolver.session
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
	compared := 0
	for entity in exported.entities {
		if entity.kind != "Type" || len(entity.fields) == 0 {
			continue
		}
		expected := strings.builder_make()
		fmt.sbprintf(&expected, "%s %s %d %d", target, entity.name, entity.size, entity.align)
		for field in entity.fields {
			fmt.sbprintf(&expected, " %s@%d", field.name, field.offset)
		}
		type := sema.type_of(session, sema.symbol_at(session, file, entity.offset))
		layout, _ := sema.layout_of_type(session, type)
		actual := strings.builder_make()
		fmt.sbprintf(&actual, "%s %s %d %d", target, entity.name, layout.size, layout.alignment)
		for field in sema.layouts_of_fields(session, type) {
			fmt.sbprintf(&actual, " %s@%d", field.symbol.name, field.offset)
		}
		testing.expect_value(t, strings.to_string(actual), strings.to_string(expected))
		compared += 1
	}
	testing.expect_value(t, compared, 14)
}
