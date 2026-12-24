package unit_tests

import "core:testing"

@(test)
tokens_say_what_every_name_is :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<struct: declaration|Player|> :: struct {
	<property: declaration|name|>: <type: defaultLibrary|string|>,
}

<enum: declaration|Color|> :: enum {
	<enum_member: declaration|Red|>,
}

<type: declaration|Value|> :: union {<type: defaultLibrary|int|>, <struct|Player|>}

<type: declaration|Colors|> :: bit_set[<enum|Color|>]

<variable: declaration readonly|LIMIT|> :: 3

<variable: declaration static|count|>: <type: defaultLibrary|int|>

<function: declaration|step|> :: proc(<parameter: declaration readonly|player|>: ^<struct|Player|>) {
	<variable: declaration|color|> := <enum|Color|>.<enum_member|Red|>
	<variable: declaration|other|>: <enum|Color|> = .<enum_member|Red|>
	<variable: static|count|> += <variable: readonly|LIMIT|> + <function: defaultLibrary|len|>(<parameter: readonly|player|>.<property|name|>)
	_, _ = <variable|color|>, <variable|other|>
}
`)
}

@(test)
aliases_look_like_what_they_stand_for :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

import <namespace: declaration defaultLibrary|f|> "core:fmt"

<type: declaration|Vec|> :: [3]<type: defaultLibrary|f32|>
<function: declaration|print|> :: <namespace: defaultLibrary|f|>.<function: defaultLibrary|println|>

<struct: declaration|Point|> :: struct {}
<struct: declaration|Spot|> :: <struct|Point|>

<function: declaration|one|> :: proc() {}
<function: declaration|two|> :: proc(<parameter: declaration readonly|x|>: <type: defaultLibrary|int|>) {}
<function: declaration|any_of|> :: proc{<function|one|>, <function|two|>}
`)
}

@(test)
generics_labels_and_named_arguments_have_tokens :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<function: declaration|pick|> :: proc(<parameter: declaration readonly|values|>: []$<type_parameter: declaration|T|>, <parameter: declaration readonly|index|> := 0) -> <type_parameter|T|> {
	<label: declaration|search|>: for <variable: declaration|value|> in <parameter: readonly|values|> {
		if <parameter: readonly|index|> == 0 {
			break <label|search|>
		}
		return <variable|value|>
	}
	return <function|pick|>(<parameter: readonly|values|>, <parameter: readonly|index|> = 1)
}

<struct: declaration|Box|> :: struct($<type_parameter: declaration|E|>: typeid) {
	<property: declaration|item|>: <type_parameter|E|>,
}

<variable: declaration static|box|> := <struct|Box|>(<type: defaultLibrary|int|>){<property|item|> = 1}
`)
}

@(test)
unresolved_names_have_no_token :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<function: declaration|step|> :: proc() {
	<variable: declaration|x|> := missing.field(also_missing)
	_ = <variable|x|>.nothing
}
`)
}

@(test)
attributes_and_directives_have_tokens :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

@(<decorator|private|> = "file", <decorator|deprecated|> = "use new")
<function: declaration deprecated|old|> :: proc() {}

@<decorator|require_results|>
<function: declaration|fresh|> :: proc() -> <type: defaultLibrary|int|> {
	<function: deprecated|old|>()
	<macro|#partial|> switch <variable: readonly defaultLibrary|ODIN_OS|> {
	case .<enum_member: defaultLibrary|Windows|>:
	}
	return <macro|#config|>(N, 1)
}
`)
}

@(test)
names_of_other_targets_still_have_tokens :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<function: declaration|step|> :: proc() {
	when <variable: readonly defaultLibrary|ODIN_OS|> == .<enum_member: defaultLibrary|Windows|> {
		<variable: declaration|x|> := 1
		_ = <variable|x|>
	}
}
`)
}

@(test)
columns_count_utf16_units :: proc(t: ^testing.T) {
	expect_tokens(t, "\ufeffpackage <namespace: declaration|main|>\r\n\r\n<function: declaration|step|> :: proc() {\r\n\t<variable: declaration|häuser|> := 1; /* 😀 */ <variable: declaration|x|> := <variable|häuser|> /* ü */ + <variable|häuser|>\r\n\t_ = <variable|x|>\r\n}\r\n")
}

@(test)
fields_cases_and_loop_values_have_tokens :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<type: declaration|Shape|> :: union {<type: defaultLibrary|int|>, <type: defaultLibrary|f32|>}

<struct: declaration|Pair|> :: struct {
	<property: declaration|a|>, <property: declaration|b|>: <type: defaultLibrary|int|>,
}

foreign <namespace|lib|> {
	<variable: declaration static|errno|>: <type: defaultLibrary|int|>
	<function: declaration|quit|> :: proc(<parameter: declaration readonly|code|>: <type: defaultLibrary|int|>) ---
}

foreign import <namespace: declaration|lib|> "system:c"

<function: declaration|step|> :: proc(<parameter: declaration readonly|s|>: <type|Shape|>) -> (<parameter: declaration|total|>: <type: defaultLibrary|int|>) {
	switch <variable: declaration|v|> in <parameter: readonly|s|> {
	case <type: defaultLibrary|int|>:
		<variable: declaration|kept|> := <variable|v|>
	case <type: defaultLibrary|f32|>:
	}
	<variable: declaration|p|> := <struct|Pair|>{<property|a|> = 1, <property|b|> = 2}
	for &<variable: declaration|item|>, <variable: declaration|i|> in <variable|p|>.<property|a|>..<<variable|p|>.<property|b|> {
	}
	@(<decorator|static|>) <variable: declaration static|seen|>: <type: defaultLibrary|bool|>
	_ = <variable: static|seen|>
	return
}
`)
}

@(test)
the_server_offers_only_what_the_editor_announces :: proc(t: ^testing.T) {
	expect_announced_tokens(t, []string{"type", "variable"}, []string{"declaration"}, `
package main

<type: declaration|Player|> :: struct {
	name: <type|string|>,
}

step :: proc(player: <type|Player|>) {
	<variable: declaration|x|> := <type|Player|>{}
	_ = <variable|x|>
}
`)
}

@(test)
a_range_answers_only_its_lines :: proc(t: ^testing.T) {
	expect_range_tokens(t, `
package main

first :: proc() {
	a := 1
}

<sel|<function: declaration|second|> :: proc() {
	<variable: declaration|b|> := 1
|>}
`)
}

@(test)
a_delta_sends_only_what_changed :: proc(t: ^testing.T) {
	expect_token_delta(t, `
package main

step :: proc() {
	first := 1
	second := 2
	third := first + second
}
`, ` package main
 
 step :: proc() {
 	first := 1
-	second := 2
+	second := first
 	third := first + second
 }
`)
}

@(test)
broken_code_still_has_tokens_for_what_is_known :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<function: declaration|step|> :: proc() {
	<variable: declaration|x|> := 1
	if <variable|x|> > {
`)
}

@(test)
names_from_other_files_have_tokens :: proc(t: ^testing.T) {
	expect_tokens(t, `=== main.odin
package <namespace: declaration|main|>

<function: declaration|step|> :: proc() {
	<function|helper|>(<variable: readonly|LIMIT|>)
	_ = <struct|Shared|>{<property|size|> = 1}
}
=== other.odin
package main

helper :: proc(limit: int) {}

LIMIT :: 3

Shared :: struct {
	size: int,
}
`)
}
