package main

import "../../../src/lsp"
import "../../../src/text"
import "../../../src/workspace"
import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Totals :: struct {
	types, edits, parameters, broken: int,
}

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintln("usage: accept-hints <directory below the Odin installation> ...")
		os.exit(2)
	}
	root := root_of_compiler()
	total: Totals
	fmt.printfln("%-32s %8s %8s %8s  %s", "package", "types", "accepted", "names", "result")
	for argument in os.args[1:] {
		accept_in_package(root, argument, &total)
		free_all(context.temp_allocator)
	}
	fmt.printfln("%-32s %8d %8d %8d  %d packages broken", "total", total.types, total.edits, total.parameters, total.broken)
}

accept_in_package :: proc(root, argument: string, total: ^Totals) {
	project := testkit.create_directory(nil)
	defer testkit.remove_directory(project)
	copy := testkit.path_in(project, argument)
	os.make_directory_all(os.dir(copy))
	if error := os.copy_directory_all(copy, testkit.path_in(root, argument)); error != nil {
		fmt.printfln("%-32s could not be copied: %v", argument, error)
		return
	}
	if strings.has_suffix(argument, "odin/parser") {
		os.copy_directory_all(testkit.path_in(project, "core/odin/ast"), testkit.path_in(root, "core/odin/ast"))
	}
	if errors := check(copy); errors != "" {
		fmt.printfln("%-32s the copy does not compile: %s", argument, errors)
		return
	}
	answers, problem := semantics.ask_compiler(copy, "")
	if problem != "" {
		fmt.printfln("%-32s %s", argument, problem)
		return
	}
	testkit.write_file(project, workspace.CONFIG_NAME, fmt.aprintf(`{{"odin_root": %q, "inlay_hints": {{"declaration_types": true, "multiple_result_types": true, "loop_types": true}}}}`, root))
	t: testing.T
	options := testkit.with_index(testkit.default_options())
	options.worker_count = 4
	client := testkit.connect_in_process(&t, nil, options, project)
	testkit.initialize(client, options)
	testkit.wait_for_index(client)
	results := make(map[string]string)
	counts: Totals
	for exported in answers.exported {
		path := answers.files[exported.file]
		content, error := os.read_entire_file(path, context.allocator)
		if error != nil || os.dir(path) != copy {
			continue
		}
		code := string(content)
		uri := workspace.uri_from_path(path, context.allocator)
		testkit.notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 1, code}})
		lines := text.line_starts(code)
		params := lsp.Inlay_Hint_Params{{uri}, {{0, 0}, text.position_at(code, lines, len(code), client.encoding)}}
		hints, answered := testkit.request_result(client, "textDocument/inlayHint", params, []lsp.Inlay_Hint)
		if !answered {
			fmt.println("no answer for", path)
			continue
		}
		edits := make([dynamic]text.Edit)
		for hint in hints {
			if hint.kind == .Parameter {
				counts.parameters += 1
				continue
			}
			counts.types += 1
			for edit in hint.text_edits {
				counts.edits += 1
				if !slice.contains(edits[:], edit) {
					append(&edits, edit)
				}
			}
		}
		result, applied := text.apply_edits(code, edits[:], client.encoding)
		if !applied {
			fmt.println("edits overlap in", path)
			continue
		}
		results[path] = result
		testkit.notify(client, "textDocument/didClose", lsp.Text_Document_Params{{uri}})
	}
	testkit.disconnect(client)
	for path, result in results {
		_ = os.write_entire_file(path, transmute([]byte)result)
	}
	errors := check(copy)
	fmt.printfln("%-32s %8d %8d %8d  %s", argument, counts.types, counts.edits, counts.parameters, "compiles" if errors == "" else errors)
	total.types += counts.types
	total.edits += counts.edits
	total.parameters += counts.parameters
	total.broken += int(errors != "")
}

check :: proc(directory: string) -> string {
	command := []string{"odin", "check", directory, "-no-entry-point"}
	state, _, errors, error := os.process_exec({command = command}, context.allocator)
	if error != nil {
		return "could not run the compiler"
	}
	return "" if state.success else string(errors)[:min(len(errors), 1500)]
}

root_of_compiler :: proc() -> string {
	_, output, _, error := os.process_exec({command = {"odin", "root"}}, context.allocator)
	if error != nil {
		fmt.eprintln("could not run the compiler")
		os.exit(1)
	}
	return strings.trim_right(strings.trim_space(string(output)), "/")
}
