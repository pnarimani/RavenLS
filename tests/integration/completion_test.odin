package integration_tests

import "../../src/lsp"
import "../../src/syntax/parser"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

@(test)
completion_knows_the_libraries_of_the_compiler :: proc(t: ^testing.T) {
	expect_completions(t, `
package game

import rl "vendor:raylib"

main :: proc() { rl.Init<|> }
`, {"InitWindow", "InitAudioDevice"}, {"CloseWindow"})
	expect_completions(t, `
package game

import "core:strings"

main :: proc() {
	builder: strings.Builder
	strings.write_byte(&builder, 1)
	builder.<|>
}
`, {"buf"})
	expect_completions(t, `
package game

import "core:os"

main :: proc() {
	if handle, error := os.open(".<|>"); error == nil {}
}
`, {}, {"open"})
	expect_completions(t, "package game\n\nmain :: proc() {\n\tcontext.<|>\n}\n", {"allocator", "temp_allocator", "logger"})
	expect_completions(t, "package game\n\nmain :: proc() {\n\tif ODIN_OS == .<|>\n}\n", {"Windows", "Darwin", "Linux"})
	expect_completions(t, "package game\n\nmain :: proc() {\n\tlist := make([dynamic]int)\n\tapp<|>\n}\n", {"append"})
}

@(private = "file")
SAMPLES :: 60

@(private = "file")
Reference :: struct {
	start, end: int,
	line:       int,
}

@(private = "file")
references_in :: proc(code: string) -> []Reference {
	scanner: parser.Tokenizer
	parser.init_tokenizer(&scanner, code, "", nil)
	found := make([dynamic]Reference)
	previous, current := parser.scan(&scanner), parser.scan(&scanner)
	for current.kind != .EOF {
		next := parser.scan(&scanner)
		is_reference := current.kind == .Ident && len(current.text) > 3 && next.kind != .Colon && next.kind != .Comma && next.kind != .Eq && next.kind != .In
		if is_reference && previous.kind != .Hash && previous.kind != .Package && previous.kind != .Import && previous.kind != .For && previous.kind != .And {
			append(&found, Reference{current.pos.offset, current.pos.offset + len(current.text), current.pos.line})
		}
		previous, current = current, next
	}
	return found[:]
}

@(private = "file")
Typed_Name :: struct {
	letters:      int,
	is_line_open: bool,
}

@(private = "file")
Places :: struct {
	asked, offered, in_reach, first: int,
	missed:                          [dynamic]string,
}

@(private = "file")
type_name :: proc(client: ^testkit.Client, file: testkit.Project_File, reference: Reference, typed: Typed_Name, places: ^Places) {
	code := file.source.text
	word := code[reference.start:reference.end]
	cursor := reference.start + (typed.letters if typed.letters > 0 else len(word))
	rest := code[reference.end:]
	if typed.is_line_open {
		rest = rest[max(0, strings.index_byte(rest, '\n')):]
	}
	current := strings.concatenate({code[:cursor], rest})
	testkit.change_document(client, file.path, current)
	params := lsp.Completion_Params {
		text_document = {testkit.uri_in(client, file.path)},
		position      = testkit.position_in(client, current, cursor),
	}
	params.ctx.trigger_kind = .Invoked
	list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
	places.asked += 1
	for item, place in list.items {
		if item.label == word || strings.trim(item.label, ".()= ") == word {
			places.offered += 1
			places.in_reach += int(place < 10)
			places.first += int(place == 0)
			return
		}
	}
	append(&places.missed, fmt.tprintf("%s:%d %s (%d offered)", file.path, reference.line, word, len(list.items)))
}

@(private = "file")
read_package :: proc(t: ^testing.T, name: string) -> []testkit.Project_File {
	directory, _ := filepath.join({ODIN_ROOT, name})
	infos, error := os.read_all_directory_by_path(directory, context.temp_allocator)
	testing.expect(t, error == nil)
	files := make([dynamic]testkit.Project_File)
	for info in infos {
		if strings.has_suffix(info.name, ".odin") {
			content, _ := os.read_entire_file(info.fullpath, context.temp_allocator)
			append(&files, testkit.Project_File{path = info.name, source = {text = string(content)}})
		}
	}
	return files[:]
}

@(test)
names_in_real_code_are_offered_near_the_top :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	two_letters, two_letters_at_the_end, whole_words: Places
	for name in ([]string{"core/strings", "core/encoding/json", "core/text/table", "core/bufio"}) {
		files := read_package(t, name)
		client := testkit.start_in_process_server(t, files, testkit.default_options())
		defer testkit.stop_server(client)
		for file in files {
			testkit.open_document(client, file.path, file.source.text)
			references := references_in(file.source.text)
			for i := 0; i < len(references); i += max(1, len(references) / (SAMPLES / 4)) {
				type_name(client, file, references[i], {letters = 2}, &two_letters)
				type_name(client, file, references[i], {letters = 2, is_line_open = true}, &two_letters_at_the_end)
				type_name(client, file, references[i], {}, &whole_words)
			}
			testkit.change_document(client, file.path, file.source.text)
		}
	}
	expect_places(t, two_letters, offered = 99, in_reach = 93, first = 65)
	expect_places(t, two_letters_at_the_end, offered = 99, in_reach = 93, first = 65)
	expect_places(t, whole_words, offered = 99, in_reach = 99, first = 99)
}

@(private = "file")
expect_places :: proc(t: ^testing.T, places: Places, offered, in_reach, first: int, loc := #caller_location) {
	is_good := places.asked >= SAMPLES * 2 && places.offered * 100 >= offered * places.asked && places.in_reach * 100 >= in_reach * places.asked && places.first * 100 >= first * places.asked
	testing.expectf(
		t,
		is_good,
		"of %d names %d are offered, %d among the first ten and %d as the first one. These are not offered:\n%s",
		places.asked,
		places.offered,
		places.in_reach,
		places.first,
		strings.join(places.missed[:], "\n"),
		loc = loc,
	)
}

@(test)
completion_knows_declarations_assembly_directives_and_field_tags :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nBase :: struct {}\n\n@(<|>)\nT :: Base\n", {"deprecated", "objc_class", "tag"}, {"thread_local", "export"})
	expect_completions(t, "package game\n\n@(<|>)\nspeed: int", {"align", "thread_local", "rodata"}, {"deprecated", "test"})
	expect_completions(t, "package game\n\n@(<|>)\nc: int : 1", {"private", "tag"}, {"thread_local", "align", "deprecated"})
	expect_completions(t, "package game\n\nforeign {\n\t@(<|>)\n\tf :: proc() ---\n}\n", {"cold", "link_name", "private"}, {"export", "no_instrumentation"})
	expect_completions(t, "package game\n\n@(private, <|>)\nheal :: proc() {}\n", {"cold"}, {"test", "private"})
	expect_completions(t, "package game\n\nmain :: proc() {\n\t@(<|>)\n\tx := 1\n}\n", {"static", "thread_local", "align"}, {"rodata", "private"})
	expect_completions(t, "package game\n\nmain :: proc() {\n\t@(<|>)\n\tT :: struct {}\n}\n", {"tag", "deprecated", "objc_class"}, {"private", "static"})
	expect_completions(t, "package game\n\nsum :: asm(a: u64) [ #<|> ] { mov a, a }\n", {"align_stack", "clobber", "preserve", "pure", "volatile"}, {"load", "partial"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `<|>`\n}\n", {"json", "fmt", "cbor"}, {"parse", "health"})
}

@(test)
completion_follows_the_program_while_its_code_is_half_typed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== game/main.odin
package game

import "../lib"

main :: proc() {
	lib.<|>
=== lib/a.odin
#+build-project-name game
package lib

help :: proc() {}
=== lib/b.odin
#+build-project-name !game
package lib

hidden :: proc() {}
`
	files, _ := testkit.parse_project(source)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	expect_completions(client, source, {"help"}, {"hidden"})
}

@(test)
completion_keeps_double_quoted_field_tags_valid_in_half_typed_code :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	testkit.expect_completion_edit(editor, "json", `
 package game

 Entity :: struct {
-	name: string "js<|>
+	name: string "json:\\"$1\\"

 main :: proc() {
`)
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"<|>\n\nmain :: proc() {\n", typed = "\"")
}

@(test)
completion_of_a_field_tag_key_keeps_the_value_in_half_typed_code :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	testkit.expect_completion_edit(editor, "json", "\n package game\n\n Entity :: struct {\n-\tname: string `js<|>:\"name\"\n+\tname: string `json:\"name\"\n\n main :: proc() {\n")
}

@(test)
completion_offers_json_options_only_after_the_name_in_half_typed_code :: proc(t: ^testing.T) {
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"<|>\n\nmain :: proc() {\n")
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"name,<|>\n\nmain :: proc() {\n", {"omitempty"})
}

@(test)
completion_offers_no_field_tags_past_text_that_is_no_tag_in_half_typed_code :: proc(t: ^testing.T) {
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:x fm<|>\n\nmain :: proc() {\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `a\n\tage: int,\n}\n\nfm<|> :: 1\n")
}

@(test)
completion_offers_the_variants_that_have_a_type_in_half_typed_code :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nShape :: union { Nope, ^Nope, int }\n\nmain :: proc() {\n\tshape: Shape\n\tswitch value in shape {\n\tcase <|>\n", {"int"}, {"^unknown"})
	expect_completions(t, "package game\n\nShape :: union { Nope, ^Nope, int }\n\nmain :: proc() {\n\tshape: Shape\n\tshape.<|>\n", {"(int)"}, {"(^unknown)"})
}

@(test)
completion_answers_in_half_typed_file_tags :: proc(t: ^testing.T) {
	expect_completions(t, "#+ <|>\n", {"build"})
	expect_no_completions(t, "#<|>+build\n")
}

@(test)
completion_treats_typed_constants_as_constants_while_half_typed :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nColor :: struct { r: u8 }\n\n@(<|>)\nRED :: Color{1}\n\nmain :: proc() {\n", {"private", "tag"}, {"deprecated", "objc_class"})
	expect_no_completions(t, "package game\n\n@(dep<|>\nLIMIT :: i64(5)\n\nmain :: proc() {\n")
}

@(test)
completion_offers_procedure_attributes_above_an_unfinished_signature :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\n@(<|>)\nheal :: proc() -> int\n", {"require_results", "cold"}, {"objc_class"})
}

@(test)
completion_gives_diverging_procedures_no_results_while_half_typed :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\n@(<|>)\ndie :: proc() -> ! {\n\tfor {\n", {"disabled", "cold"}, {"require_results"})
}

@(test)
completion_offers_library_code_for_a_root_package_without_main :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== specs/specs.odin
package specs

import "../lib"

check :: proc() {
	lib.<|>
=== lib/a.odin
#+build-project-name specs
package lib

help :: proc() {}
=== lib/b.odin
#+build-project-name other
package lib

hidden :: proc() {}
=== game/main.odin
package game

import "../lib"

main :: proc() {}
`
	files, _ := testkit.parse_project(source)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	expect_completions(client, source, {"help"}, {"hidden"})
}
