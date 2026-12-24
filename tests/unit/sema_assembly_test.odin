package unit_tests

import "core:testing"

@(test)
assembly_templates_resolve_their_operands :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: count|COUNT|> :: 3
<def: global mov|mov|> :: 1
<def: again|again|> :: 2

sum :: asm(<def: a|a|>, <def: b|b|>: u64, <def: p|p|>: ^u64) -> (<def: r|r|>: u64) [
	<ref: a|a|> -> <ref: r|r|> = %rax,
	<def: t|t|>: <type: u64|u64|> = %rcx,
	#clobber %flags,
] {
	<nothing|mov|> <ref: t|t|>, <ref: count|COUNT|>
.<nothing|again|>:
	add <ref: r|r|>, <ref: b|b|>
	add <ref: r|r|>, [<ref: p|p|> + 8]
	add <ref: r|r|>, [<ref: p|p|> + <ref: t|t|> * 8]
	dec <type: u64|t|>
	jnz .<nothing|again|>
	add <ref: r|r|>, <nothing|missing|>
}

main :: proc() {
	x := u64(<ref: global mov|mov|>)
	<type: u64|sum(1, 2, &x)|>
	<nothing|t|>
}
`)
}
