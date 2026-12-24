package e2e_tests

import "core:testing"

@(test)
semantic_tokens_colour_a_program_and_send_only_changes :: proc(t: ^testing.T) {
	source := `
package main

import "core:strings"

Level :: enum {
	Low,
}

main :: proc() {
	level := Level.Low
	_ = strings.to_upper("a")
	_ = level
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_tokens(client, `
package <namespace: declaration|main|>

import "core:strings"

<enum: declaration|Level|> :: enum {
	<enum_member: declaration|Low|>,
}

<function: declaration|main|> :: proc() {
	<variable: declaration|level|> := <enum|Level|>.<enum_member|Low|>
	_ = <namespace: defaultLibrary|strings|>.<function: defaultLibrary|to_upper|>("a")
	_ = <variable|level|>
}
`)
	expect_token_delta(client, source, ` package main
 
 import "core:strings"
 
 Level :: enum {
 	Low,
+	High,
 }
 
 main :: proc() {
 	level := Level.Low
 	_ = strings.to_upper("a")
 	_ = level
 }
`)
}
