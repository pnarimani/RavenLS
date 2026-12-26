package unit_tests

import "../../src/lsp"
import "../../src/compiler"
import "../testkit"
import "core:encoding/json"
import "core:fmt"
import format "core:odin/tool-format"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"

compiler_output :: proc(path: string, source: testkit.Marked_Source, more_lines: []string = nil) -> string {
	reported := make([dynamic]format.Diagnostic)
	for range in source.ranges {
		before := source.text[:range.start]
		line_start := strings.last_index_byte(before, '\n') + 1
		column := utf8.rune_count(before[line_start:]) + 1
		lines := make([dynamic]string)
		append(&lines, range.message)
		append(&lines, ..more_lines)
		append(&reported, format.Diagnostic{range.label, {path, range.start, strings.count(before, "\n") + 1, column, column + utf8.rune_count(source.text[range.start:range.end])}, lines[:]})
	}
	encoded, _ := json.marshal(format.Diagnostics{len(reported), reported[:]}, {pretty = true})
	return string(encoded)
}

@(private = "file")
read_problems :: proc(t: ^testing.T, source: testkit.Marked_Source, more_lines: []string = nil, loc := #caller_location) -> []compiler.Problem {
	report, ok := compiler.read_report(compiler_output("/game/main.odin", source, more_lines))
	testing.expect(t, ok, "the report is unreadable", loc = loc)
	problems := make([]compiler.Problem, len(report.errors))
	files := compiler.Code_Lookup {
		find = proc(data: rawptr, path: string) -> (code: string, ok: bool) {
			return "package game\n\nheal :: proc() {}\n", testkit.slashed(path, context.temp_allocator) == "/game/größe (1)/player.odin"
		},
	}
	for reported, i in report.errors {
		problems[i] = compiler.problem_from(reported, source.text, files)
	}
	return problems
}

@(private = "file")
expect_read :: proc(t: ^testing.T, reported, shown: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	source, malformed := testkit.parse_markers(reported)
	testing.expect_value(t, malformed, "", loc = loc)
	testing.expect_value(t, render_problems(source.text, read_problems(t, source, loc = loc)), shown, loc = loc)
}

@(test)
reported_columns_become_byte_ranges :: proc(t: ^testing.T) {
	source := `
package game

größe: int = <error: Cannot convert|"zwölf"|> ; old<warning: old is deprecated: use new|er|>()
`
	expect_read(t, source, source)
}

@(test)
a_problem_without_a_width_covers_the_code_it_points_at :: proc(t: ^testing.T) {
	expect_read(t, `
import <error: Path does not exist||>"core:nothing"
<error: Path does not exist||>import fmt "core:nothing" // why
<error: Redeclaration||>heal_all :: proc() {}
name := <error: Not terminated||>"a \" b" + "c"
name <error: Expected||>= 1
`, `
import <error: Path does not exist|"core:nothing"|>
<error: Path does not exist|import fmt "core:nothing"|> // why
<error: Redeclaration|heal_all|> :: proc() {}
name := <error: Not terminated|"a \" b"|> + "c"
name <error: Expected|=|> 1
`)
}

@(test)
a_problem_at_the_end_of_a_line_covers_the_last_character_before_it :: proc(t: ^testing.T) {
	expect_read(t, "name := ä  <error: Expected an operand||>\n", "name := <error: Expected an operand|ä|>  \n")
	expect_read(t, "main :: proc() {\n\n<error: Expected '}'||>", "main :: proc() <error: Expected '}'|{|>\n\n")
	expect_read(t, "<error: Expected a package||>", "<error: Expected a package||>")
}

@(test)
messages_lose_their_category :: proc(t: ^testing.T) {
	expect_read(t, "<error: Syntax Error: Expected an operand|x|>", "<error: Expected an operand|x|>")
	expect_read(t, "<warning: Warning: unused define|x|>", "<warning: unused define|x|>")
}

@(test)
messages_keep_every_line_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, _ := testkit.parse_markers("player.<error: 'player' has no field 'heath'|heath|>")
	problems := read_problems(t, source, {"\tSuggestion: Did you mean?", "\t\thealth", "\t\thealth", ""})
	testing.expect_value(t, problems[0].message, "'player' has no field 'heath'\n\tSuggestion: Did you mean?\n\t\thealth")
}

@(test)
other_places_become_related_locations :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, _ := testkit.parse_markers("<error: Redeclaration of 'heal'|heal|> :: proc() {}")
	problems := read_problems(t, source, {
		"\tat /game/größe (1)/player.odin(3:1)",
		"\tplayer.heal :: proc()    at /game/größe (1)/player.odin(3:1)",
		"\tat /game/gone.odin(3:1)",
	})
	testing.expect_value(t, problems[0].message, "Redeclaration of 'heal'\n\tplayer.heal :: proc()\n\tat /game/gone.odin(3:1)")
	if testing.expect_value(t, len(problems[0].related), 2) {
		code := "package game\n\nheal :: proc() {}\n"
		for related in problems[0].related {
			testing.expect_value(t, testkit.slashed(related.path, context.temp_allocator), "/game/größe (1)/player.odin")
			testing.expect_value(t, code[related.start:related.end], "heal")
		}
		testing.expect_value(t, problems[0].related[0].message, "here")
		testing.expect_value(t, problems[0].related[1].message, "player.heal :: proc()")
	}
}

@(test)
unused_and_deprecated_code_is_tagged :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, _ := testkit.parse_markers("<error: 'fmt' declared but not used|fmt|> <warning: old is deprecated: use new|old|> <error: Undeclared name: x|x|>")
	problems := read_problems(t, source)
	testing.expect(t, slice.equal(problems[0].tags, []lsp.Diagnostic_Tag{.Unnecessary}))
	testing.expect(t, slice.equal(problems[1].tags, []lsp.Diagnostic_Tag{.Deprecated}))
	testing.expect_value(t, len(problems[2].tags), 0)
}

@(test)
only_syntax_errors_count_as_syntax :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, _ := testkit.parse_markers("<error: Syntax Error: Expected an operand|x|> <error: Undeclared name: y|y|>")
	problems := read_problems(t, source)
	testing.expect(t, problems[0].is_syntax)
	testing.expect(t, !problems[1].is_syntax)
}

@(test)
reports_are_found_behind_other_output :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, _ := testkit.parse_markers("<error: Undeclared name: x|x|>")
	report, ok := compiler.read_report(fmt.tprintf("some {note}\n%s\n", compiler_output("/game/main.odin", source)))
	testing.expect(t, ok)
	testing.expect_value(t, len(report.errors), 1)
}

@(test)
silence_is_a_report_without_problems :: proc(t: ^testing.T) {
	report, ok := compiler.read_report("\n")
	testing.expect(t, ok)
	testing.expect_value(t, len(report.errors), 0)
}

@(test)
garbage_is_no_report :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for output in ([]string{"Unknown flag: 'overlay'", "{\n\t\"error_count\": 2,\n\t\"errors\": [", "{\n\"a\": \xff\xfe", "[]"}) {
		_, ok := compiler.read_report(output)
		testing.expectf(t, !ok, "%q was accepted", output)
	}
}

@(test)
the_callers_of_a_generic_procedure_become_related_locations :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, _ := testkit.parse_markers("total := <error: Operator '+' is not allowed|a + b|>")
	problems := read_problems(t, source, {"\t/game/größe (1)/player.odin(3:1) instantiated as 'add($T=string)'", "\t/game/gone.odin(3:1) instantiated as 'add($T=string)'"})
	testing.expect_value(t, problems[0].message, "Operator '+' is not allowed\ninstantiated as 'add($T=string)'\n\t/game/gone.odin(3:1) instantiated as 'add($T=string)'")
	if testing.expect_value(t, len(problems[0].related), 1) {
		related := problems[0].related[0]
		testing.expect_value(t, testkit.slashed(related.path, context.temp_allocator), "/game/größe (1)/player.odin")
		testing.expect_value(t, related.message, "instantiated as 'add($T=string)'")
		code := "package game\n\nheal :: proc() {}\n"
		testing.expect_value(t, code[related.start:related.end], "heal")
		testing.expect(t, related.is_call_site)
	}
}

@(test)
a_previous_declaration_is_not_a_call :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, _ := testkit.parse_markers("<error: Redeclaration of 'heal'|heal|> :: proc() {}")
	problems := read_problems(t, source, {"\tat /game/größe (1)/player.odin(3:1)"})
	if testing.expect_value(t, len(problems[0].related), 1) {
		testing.expect(t, !problems[0].related[0].is_call_site)
	}
}

@(test)
a_single_character_at_the_start_of_a_word_covers_the_word :: proc(t: ^testing.T) {
	expect_read(t, `
<error: No such field|p|>layer.health = 1
x := <error: Not a boolean|g|>rößer
a <error: Not allowed|+|> b
pla<error: Unexpected|y|>er
names<error: Not a map|[|>0]
`, `
<error: No such field|player|>.health = 1
x := <error: Not a boolean|größer|>
a <error: Not allowed|+|> b
pla<error: Unexpected|y|>er
names<error: Not a map|[|>0]
`)
}

@(test)
reported_paths_are_written_the_way_this_system_writes_them :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source, malformed := testkit.parse_markers("<error: Redeclaration|name|>")
	testing.expect_value(t, malformed, "")
	report, ok := compiler.read_report(compiler_output("/game/main.odin", source))
	testing.expect(t, ok, "the report is unreadable")
	expected, _ := os.clean_path("/game/main.odin", context.temp_allocator)
	testing.expect_value(t, report.errors[0].pos.file, expected)
}
