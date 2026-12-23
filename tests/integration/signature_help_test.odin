package integration_tests

import "../testkit"
import "core:strings"
import "core:testing"

@(test)
signature_help_knows_the_core_library :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

import "core:strings"

main :: proc() { strings.repeat("a", <|>) }
`, "repeat(s: string, <|count: int|>, allocator := context.allocator, loc := #caller_location) -> (res: string, err: Allocator_Error)")
	expect_signatures(t, `
package game

import "core:fmt"

main :: proc() { fmt.printfln("%v %v", 1, <|>
}
`, "printfln(fmt: string, <|args: ..any|>, flush := true) -> (bytes_written: int)")
}

@(test)
signature_help_selects_among_the_overloads_of_builtins :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

main :: proc() {
	names: [dynamic]string
	delete(names, <|>)
}
`, `
  delete_string(str: string, <|allocator := context.allocator|>, loc := #caller_location) -> Allocator_Error
  delete_cstring(str: cstring, <|allocator := context.allocator|>, loc := #caller_location) -> Allocator_Error
> delete_dynamic_array(array: [dynamic]string, <|loc := #caller_location|>) -> Allocator_Error
  delete_slice(array: $T/[]$E, <|allocator := context.allocator|>, loc := #caller_location) -> Allocator_Error
  delete_map(m: $T/map[$K]$V, <|loc := #caller_location|>) -> Allocator_Error
  delete_soa_slice(array: $T/#soa[]$E, <|allocator := context.allocator|>, loc := #caller_location) -> Allocator_Error
  delete_soa_dynamic_array(array: $T/#soa[dynamic]$E, <|loc := #caller_location|>) -> Allocator_Error
  delete_string16(str: string16, <|allocator := context.allocator|>, loc := #caller_location) -> Allocator_Error
  delete_cstring16(str: cstring16, <|allocator := context.allocator|>, loc := #caller_location) -> Allocator_Error`)
}

@(test)
signature_help_knows_foreign_procedures :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

import rl "vendor:raylib"

main :: proc() { rl.DrawText("a", 1, <|>
	rl.EndDrawing()
}
`, "DrawText(text: cstring, posX: i32, <|posY: i32|>, fontSize: i32, color: Color)")
}

@(test)
signature_help_appears_while_a_call_is_typed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	written := `result := heal("ab", amount = max(1, 2), silent = true)`
	source := "package game\n\nheal :: proc(name: string, amount := 1, silent := false) -> int { return 1 }\n\nmain :: proc() {\n\t"
	for ending in ([]string{"\n}\n", "", "\n\tother := 1\n\theal(\"b\")\n}\n"}) {
		for end in strings.index_byte(written, '(') + 1 ..= len(written) {
			typed := written[:end]
			expected: string
			switch {
			case end == len(written):
				expect_no_signatures(t, strings.concatenate({source, typed, "<|>", ending}))
				continue
			case strings.contains(typed, "max(") && !strings.contains(typed, "2)"):
				expected = "max(<|values: ..T|>) -> T"
			case strings.contains(typed, "silent ="):
				expected = "heal(name: string, amount := 1, <|silent := false|>) -> int"
			case strings.contains(typed, "amount =") && !strings.contains(typed, "),"):
				expected = "heal(name: string, <|amount := 1|>, silent := false) -> int"
			case strings.contains(typed, "),"):
				expected = "heal(name: string, amount := 1, silent := false) -> int"
			case strings.contains(typed, ","):
				expected = "heal(name: string, <|amount := 1|>, silent := false) -> int"
			case:
				expected = "heal(<|name: string|>, amount := 1, silent := false) -> int"
			}
			expect_signatures(t, strings.concatenate({source, typed, "<|>", ending}), expected)
		}
	}
}

@(test)
signature_help_follows_edits_of_the_procedure :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n\nheal :: proc(amount: int) {}\n\nmain :: proc() { heal(1) }\n")
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	testkit.type_in_editor(client, `
 package game
 
-heal :: proc(amount: int) {}
+heal :: proc(name: string, amount: int) {}
 
-main :: proc() { heal(1) }
+main :: proc() { heal("a", ) }
`)
	expect_signatures(client, `
package game

heal :: proc(name: string, amount: int) {}

main :: proc() { heal("a", <|>) }
`, "heal(name: string, <|amount: int|>)")
}

@(test)
signature_help_knows_procedures_of_the_language :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

least := min(1, 2, <|>)
`, "min(<|values: ..T|>) -> T")
	expect_signatures(t, `
package game

zipped := soa_zip(first, <|>)
`, "soa_zip(<|slices: ...|>) -> #soa[]Struct")
	expect_signatures(t, `
package game

Point :: struct { x: int }
offset := offset_of(Point, <|>)
`, `
  offset_of(selector: $T) -> uintptr
> offset_of($T: typeid, <|member: $M|>) -> uintptr`)
}
