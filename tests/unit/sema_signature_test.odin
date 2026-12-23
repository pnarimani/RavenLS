package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
SIGNATURE_PROJECT :: `
=== main.odin
package game

import "core:strings"

Level :: enum { Low, High }
Entity :: struct { name: string }

open :: proc(path: string, level: Level = .High, retries := 1 + 2, scale: f32 = 0.5) -> (entity: ^Entity, ok: bool) { return }
write :: proc(entity: ^Entity, parts: ..any, separator := ", ", loc := #caller_location) -> int { return 0 }
make_list :: proc($T: typeid, $N: int, items: []$E, allocator := context.allocator) -> [N]T { return {} }
unnamed :: proc "c" (int, ^Entity) -> bool { return true }
quit :: proc() -> ! { for {} }
printf :: proc "c" (format: cstring, #c_vararg args: ..any) {}
callback: proc(entity: ^Entity, delta: f32 = 1)
not_callable := 1

main :: proc() {
	open()
	write()
	make_list(f32, 2, []int{})
	unnamed()
	quit()
	printf()
	callback()
	strings.split_n()
	not_callable
}
`

@(private = "file")
expect_signature :: proc(t: ^testing.T, resolver: ^testkit.Resolver, usage, expected: string, loc := #caller_location) {
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
	symbol := sema.symbol_at(&resolver.session, file, strings.last_index(file.text, usage) + strings.last_index_byte(usage, '.') + 1)
	signature, ok := sema.signature_of(&resolver.session, sema.type_of(&resolver.session, symbol))
	testing.expect_value(t, signature.text if ok else "no signature", expected, loc = loc)
}

@(test)
signatures_show_names_and_default_values :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(SIGNATURE_PROJECT)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)

	expect_signature(t, resolver, "open", "proc(path: string, level: Level = .High, retries := 1 + 2, scale: f32 = 0.5) -> (entity: ^Entity, ok: bool)")
	expect_signature(t, resolver, "write", `proc(entity: ^Entity, parts: ..any, separator := ", ", loc := #caller_location) -> int`)
	expect_signature(t, resolver, "make_list", "proc($T: typeid, $N: int, items: []$E, allocator := context.allocator) -> [$N]$T")
	expect_signature(t, resolver, "unnamed", `proc "cdecl" (int, ^Entity) -> bool`)
	expect_signature(t, resolver, "quit", "proc() -> !")
	expect_signature(t, resolver, "printf", `proc "cdecl" (format: cstring, #c_vararg args: ..any)`)
	expect_signature(t, resolver, "callback", "proc(entity: ^Entity, delta: f32 = 1)")
	expect_signature(t, resolver, "strings.split_n", "proc(s: string, sep: string, n: int, allocator := context.allocator, loc := #caller_location) -> (res: []string, err: Allocator_Error)")
	expect_signature(t, resolver, "not_callable", "no signature")
}

@(test)
parameters_know_their_place_in_the_signature :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(SIGNATURE_PROJECT)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	session := &resolver.session
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))

	signature, ok := sema.signature_of(session, sema.type_of(session, sema.symbol_at(session, file, strings.index(file.text, "write ::"))))
	testing.expect(t, ok)
	described := make([dynamic]string)
	for parameter in signature.parameters {
		append(&described, signature.text[parameter.start:parameter.end], parameter.default_value)
	}
	expect_names(t, described[:], {
		"entity: ^Entity", "",
		"parts: ..any", "",
		`separator := ", "`, `", "`,
		"loc := #caller_location", "#caller_location",
	})
	testing.expect_value(t, signature.parameters[1].symbol.name, "parts")
}
