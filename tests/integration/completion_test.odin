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

@(test)
names_in_real_code_are_offered_from_their_second_letter_on :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for name in ([]string{"core/strings", "core/encoding/json", "core/text/table", "core/bufio"}) {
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
		client := testkit.start_in_process_server(t, files[:], testkit.default_options())
		defer testkit.stop_server(client)
		missed := make([dynamic]string)
		asked := 0
		for file in files {
			code := file.source.text
			references := references_in(code)
			for i := 0; i < len(references); i += max(1, len(references) / (SAMPLES / 4)) {
				reference := references[i]
				typed := reference.start + 2
				current := strings.concatenate({code[:typed], code[reference.end:]})
				if file.path not_in client.documents {
					testkit.open_document(client, file.path, code)
				}
				testkit.change_document(client, file.path, current)
				params := lsp.Completion_Params {
					text_document = {testkit.uri_in(client, file.path)},
					position      = testkit.position_in(client, current, typed),
				}
				params.ctx.trigger_kind = .Invoked
				list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
				word := code[reference.start:reference.end]
				is_offered := false
				for item in list.items {
					is_offered ||= item.label == word || strings.trim(item.label, ".()= ") == word
				}
				asked += 1
				if !is_offered {
					append(&missed, fmt.tprintf("%s:%d %s (%d offered)", file.path, reference.line, word, len(list.items)))
				}
			}
			testkit.change_document(client, file.path, code)
		}
		testing.expectf(t, asked >= SAMPLES / 3 && len(missed) * 50 <= asked, "%s: %d of %d names are not offered:\n%s", name, len(missed), asked, strings.join(missed[:], "\n"))
	}
}
