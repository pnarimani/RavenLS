package unit_tests

import "core:fmt"
import "../../src/request"
import "../../src/cancellation"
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
	<label: declaration|search|>: for <variable: declaration readonly|value|> in <parameter: readonly|values|> {
		if <parameter: readonly|index|> == 0 {
			break <label|search|>
		}
		return <variable: readonly|value|>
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
	switch <variable: declaration readonly|v|> in <parameter: readonly|s|> {
	case <type: defaultLibrary|int|>:
		<variable: declaration|kept|> := <variable: readonly|v|>
	case <type: defaultLibrary|f32|>:
	}
	<variable: declaration|p|> := <struct|Pair|>{<property|a|> = 1, <property|b|> = 2}
	for &<variable: declaration|item|>, <variable: declaration readonly|i|> in <variable|p|>.<property|a|>..<<variable|p|>.<property|b|> {
	}
	@(<decorator|static|>) <variable: declaration static|seen|>: <type: defaultLibrary|bool|>
	_ = <variable: static|seen|>
	switch &<variable: declaration|changed|> in <parameter: readonly|s|> {
	case <type: defaultLibrary|int|>:
		<variable|changed|> = 1
	case <type: defaultLibrary|f32|>:
	}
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

@(test)
value_parameters_of_generics_look_like_type_parameters :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<struct: declaration|Grid|> :: struct($<type_parameter: declaration|N|>: <type: defaultLibrary|int|>) {
	<property: declaration|cells|>: [<type_parameter|N|>]<type: defaultLibrary|int|>,
}

<function: declaration|count|> :: proc(<parameter: declaration readonly|list|>: [$<type_parameter: declaration|M|>]<type: defaultLibrary|int|>) {
	_ = <type_parameter|M|>
}
`)
}

@(test)
remembered_tokens_belong_to_one_file_and_the_oldest_are_forgotten :: proc(t: ^testing.T) {
	results: request.Token_Results
	request.init_token_results(&results)
	defer request.destroy_token_results(&results)
	context.allocator = context.temp_allocator
	shared := request.Shared{results = &results}
	ctx := request.Context{shared = &shared}
	first := request.remember_tokens(&ctx, "file:///first.odin", {1, 2, 3, 4, 5})
	_, of_another := request.recall_tokens(&ctx, "file:///second.odin", first)
	testing.expect(t, !of_another, "a result of another file was recalled")
	data, known := request.recall_tokens(&ctx, "file:///first.odin", first)
	testing.expect(t, known && len(data) == 5)
	for i in 0 ..< 100 {
		request.remember_tokens(&ctx, fmt.tprintf("file:///%d.odin", i), {1, 2, 3, 4, 5})
	}
	_, still_known := request.recall_tokens(&ctx, "file:///first.odin", first)
	testing.expect(t, !still_known, "results are never forgotten")
}

@(test)
a_cancelled_request_keeps_the_result_the_editor_has :: proc(t: ^testing.T) {
	results: request.Token_Results
	request.init_token_results(&results)
	defer request.destroy_token_results(&results)
	context.allocator = context.temp_allocator
	shared := request.Shared{results = &results}
	ctx := request.Context{shared = &shared}
	first := request.remember_tokens(&ctx, "file:///first.odin", {1, 2, 3, 4, 5})
	cancellation.cancel(&ctx.cancellation)
	testing.expect_value(t, request.remember_tokens(&ctx, "file:///first.odin", {1, 2, 3, 4, 5}), "")
	_, known := request.recall_tokens(&ctx, "file:///first.odin", first)
	testing.expect(t, known, "the cancelled request replaced the result")
}

@(test)
a_delta_of_a_repeated_line_keeps_both_ends :: proc(t: ^testing.T) {
	expect_token_delta(t, `
package main

step :: proc(x: int) {
	_ = x
	_ = x
}
`, ` package main
 
 step :: proc(x: int) {
 	_ = x
+	_ = x
 	_ = x
 }
`)
}

@(test)
types_are_coloured_where_they_are_used :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|spatial|>

import "core:dynlib"

<enum: declaration|Status|> :: enum <type: defaultLibrary|i32|> {<enum_member: declaration|Success|>, <enum_member: declaration|Failure|>}
<type: declaration|Context|> :: distinct <type: defaultLibrary|rawptr|>
<type: declaration|Binaural_Effect|> :: distinct <type: defaultLibrary|rawptr|>
<struct: declaration|Context_Settings|> :: struct {<property: declaration|version|>: <type: defaultLibrary|u32|>}
<struct: declaration|Audio_Buffer|> :: struct {<property: declaration|channels|>: <type: defaultLibrary|i32|>}

<struct: declaration|Api|> :: struct {
	<property: declaration|ContextCreate|>:       proc "c" (<parameter: declaration readonly|settings|>: ^<struct|Context_Settings|>, <parameter: declaration readonly|ctx|>: ^<type|Context|>) -> <enum|Status|>,
	<property: declaration|BinauralEffectApply|>: proc "c" (<parameter: declaration readonly|effect|>: <type|Binaural_Effect|>, <parameter: declaration readonly|input|>, <parameter: declaration readonly|output|>: ^<struct|Audio_Buffer|>) -> <enum|Status|>,
	<property: declaration|__handle|>:            <namespace: defaultLibrary|dynlib|>.<type: defaultLibrary|Library|>,
}

<struct: declaration|Spatial|> :: struct {
	<property: declaration|api|>:         <struct|Api|>,
	<property: declaration|ctx|>:         <type|Context|>,
	<property: declaration|effects|>:     []<type|Binaural_Effect|>,
	<property: declaration|left|>, <property: declaration|right|>: []<type: defaultLibrary|f32|>,
}

<function: declaration|init|> :: proc(<parameter: declaration readonly|s|>: ^<struct|Spatial|>, <parameter: declaration readonly|rate|>, <parameter: declaration readonly|slots|>: <type: defaultLibrary|int|>, <parameter: declaration readonly|library|> := "") -> <type: defaultLibrary|bool|> {
	<parameter: readonly|s|>^ = {}
	<variable: declaration|path|> := <parameter: readonly|library|>
	<variable: declaration|count|>, <variable: declaration|loaded|> := <namespace: defaultLibrary|dynlib|>.<function: defaultLibrary|initialize_symbols|>(&<parameter: readonly|s|>.<property|api|>, <variable|path|>, "ipl")
	return <variable|loaded|> && <variable|count|> > 0
}
`)
}

@(test)
a_call_through_a_selector_colours_each_name_once :: proc(t: ^testing.T) {
	expect_tokens(t, `
package <namespace: declaration|main|>

<struct: declaration|Visitor|> :: struct {
	<property: declaration|visit|>: proc(<parameter: declaration readonly|v|>: ^<struct|Visitor|>, <parameter: declaration readonly|depth|>: <type: defaultLibrary|int|>),
}

<function: declaration|walk|> :: proc(<parameter: declaration readonly|v|>: ^<struct|Visitor|>) {
	<parameter: readonly|v|>-><property|visit|>(1)
}
`)
}
