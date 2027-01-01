package unit_tests

import "core:testing"

@(test)
hover_explains_basic_types :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

health: in<|>t
`, "```odin\nint\n```\n\nA signed integer as wide as a register")
	expect_hover(t, `
package game

health: in<|>t
`, "Size 8 bytes, alignment 8")
}

@(test)
hover_explains_builtin_procedures :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

count := le<|>n("abc")
`, "```odin\nlen :: proc(array: Array_Type) -> int\n```\n\nBuilt into the language")
	expect_hover(t, `
package game

count := size_<|>of(int)
`, "The size of a type or value in bytes, at compile time.")
	expect_hover(t, `
package game

main :: proc() {
	list: [dynamic]int
	appe<|>nd(&list, 1)
}
`, "From package `base:runtime`, visible everywhere")
}

@(test)
hover_explains_intrinsics :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

import "base:intrinsics"

ones := intrinsics.count_o<|>nes(u8(3))
`, "```odin\ncount_ones :: proc(x: $T) -> T where type_is_integer(T) || type_is_simd_vector(T)\n```\n\nFrom package `base:intrinsics`\n\n---\n\nHow many bits are one.")
	expect_hover(t, `
package game

import "base:intrinsics"

main :: proc() {
	count: int
	intrinsics.atomic_add_exp<|>licit(&count, 1, .Relaxed)
}
`, "Adds to the value in one atomic step")
}

@(test)
hover_explains_constants_of_the_compiler :: proc(t: ^testing.T) {
	expect_hover(t, `
=== ravenls.json5
{"target": "linux_amd64"}
=== main.odin
package game

when ODIN_<|>OS == .Linux {}
`, "```odin\nODIN_OS: Odin_OS_Type\n```")
	expect_hover(t, `
=== ravenls.json5
{"target": "linux_amd64"}
=== main.odin
package game

when ODIN_<|>OS == .Linux {}
`, "Value: `.Linux` = `3`")
}

@(test)
hover_explains_keywords :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

main :: proc() { de<|>fer free(nil) }
`, "```odin\ndefer\n```\n\nRuns the statement at the end of the scope")
	expect_hover(t, `
package game

main :: proc() { con<|>text.user_index = 1 }
`, "```odin\ncontext: Context\n```\n\nThe implicit context")
	expect_hover(t, `
package game

value := ca<|>st(f32)1
`, "Converts a value to the type in parentheses.")
	expect_hover(t, `
package game

pointer: rawptr = ni<|>l
`, "The empty value of pointers")
}

@(test)
hover_ignores_keywords_in_comments_strings_and_names :: proc(t: ^testing.T) {
	expect_no_hover(t, `
package game

// only f<|>or players
main :: proc() {}
`)
	expect_hover(t, `
package game

text := "only f<|>or players"
`, "Untyped string, 16 bytes")
	expect_no_hover(t, `
package game

value := unknown.f<|>or_all
`)
}

@(test)
hover_explains_directives :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Direction :: enum { North, South }

main :: proc(facing: Direction) {
	#par<|>tial switch facing { case .North: }
}
`, "```odin\n#partial\n```\n\nThe `switch` need not cover every value")
	expect_hover(t, `
package game

Header :: struct #pac<|>ked { kind: u8, size: u32 }
`, "Leaves no gaps between the fields")
	expect_hover(t, `
package game

log :: proc(loc := #caller_loc<|>ation) {}
`, "the place in the code where the procedure was called")
}

@(test)
hover_explains_attributes :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

@(require_re<|>sults)
heal :: proc() -> int { return 1 }
`, "```odin\n@(require_results)\n```\n\nThe caller must use the results.")
	expect_hover(t, `
package game

@(pri<|>vate="file")
heal :: proc() {}
`, "Hides the name from other packages")
	expect_hover(t, `
package game

@(al<|>ign=8)
speed: int
`, "```odin\n@(align)\n```\n\nSets the alignment of the variable in bytes.")
}

@(test)
hover_explains_the_tags_of_struct_fields :: proc(t: ^testing.T) {
	expect_hover(t, "\npackage game\n\nEntity :: struct {\n\tname: string `"+`js<|>on:"name"`+"`\n}\n", "```odin\njson:\"name\"\n```\n\nThe key in JSON")
	expect_hover(t, "\npackage game\n\nEntity :: struct {\n\tname: string `"+`json:"na<|>me"`+"`\n}\n", "The key in JSON")
	expect_hover(t, "\npackage game\n\nEntity :: struct {\n\tname: string `"+`fm<|>t:"v"`+"`\n}\n", "How `fmt` prints or reads this field")
}

@(test)
hover_explains_the_tags_of_a_file :: proc(t: ^testing.T) {
	expect_hover(t, `
#+bui<|>ld linux
package game
`, "```odin\n#+build\n```\n\nCompiles the file only for the listed targets.")
	expect_hover(t, `
#+feature dynamic-literals using-<|>stmt
package game
`, "```odin\n#+feature using-stmt\n```\n\nAllows `using` as a statement and on parameters.")
	expect_hover(t, `
#+vet !unused-<|>imports
package game
`, "```odin\n#+vet !unused-imports\n```\n\nReports imports that are not used.")
	expect_hover(t, `
#+analysis !es<|>cape
package game
`, "```odin\n#+analysis !escape\n```\n\nLooks for pointers to the stack")
}

@(test)
hover_explains_the_directives_of_an_assembly_template :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

first :: proc(x: u64) -> u64 {
	return asm(a: u64) -> (b: u64) [ #vola<|>tile, #clobber memory ] { mov b, a }(x)
}
`, "```odin\n#volatile\n```\n\nThe assembly template does more than")
}
