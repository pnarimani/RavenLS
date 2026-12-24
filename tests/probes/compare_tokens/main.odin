package main

import "../../../src/lsp"
import "../../../src/workspace"
import "../../testkit"
import "core:fmt"
import export "core:odin/tool-format"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Place :: struct {
	count:    int,
	examples: [dynamic]string,
}

Tally :: struct {
	names, agreed, missing: int,
	disagreements:          map[string]^Place,
}

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintln("usage: compare-tokens <collection/package or directory> ...")
		os.exit(2)
	}
	root := root_of_compiler()
	project := testkit.create_directory(nil)
	defer testkit.remove_directory(project)
	testkit.write_file(project, workspace.CONFIG_NAME, fmt.aprintf(`{{"odin_root": %q}}`, root))

	total: Tally
	total.disagreements = make(map[string]^Place)
	fmt.printfln("%-32s %8s %8s %8s %8s", "package", "names", "agreed", "none", "other")
	for argument in os.args[1:] {
		directory := argument if strings.has_prefix(argument, "/") else testkit.path_in(root, argument)
		before_names, before_agreed, before_missing := total.names, total.agreed, total.missing
		compare_package(project, argument, directory, &total)
		names, agreed, missing := total.names - before_names, total.agreed - before_agreed, total.missing - before_missing
		fmt.printfln("%-32s %8d %8d %8d %8d", argument, names, agreed, missing, names - agreed - missing)
		free_all(context.temp_allocator)
	}
	fmt.printfln("%-32s %8d %8d %8d %8d", "total", total.names, total.agreed, total.missing, total.names - total.agreed - total.missing)
	causes := make([dynamic]string)
	for cause in total.disagreements {
		append(&causes, cause)
	}
	context.user_ptr = &total
	slice.sort_by(causes[:], proc(a, b: string) -> bool {
		tally := (^Tally)(context.user_ptr)
		return tally.disagreements[a].count > tally.disagreements[b].count
	})
	for cause in causes {
		place := total.disagreements[cause]
		fmt.printfln("\n%6d %s", place.count, cause)
		for example in place.examples {
			fmt.println("      ", example)
		}
	}
}

compare_package :: proc(project, name, directory: string, total: ^Tally) {
	answers, problem := ask_compiler(directory)
	if problem != "" {
		fmt.printfln("%s: %s", name, problem)
		return
	}
	t: testing.T
	options := testkit.with_index(testkit.default_options())
	options.worker_count = 4
	client := testkit.connect_in_process(&t, nil, options, project)
	defer testkit.disconnect(client)
	testkit.initialize(client, options)
	testkit.wait_for_index(client)
	for exported in answers.exported {
		path := answers.files[exported.file]
		content, error := os.read_entire_file(path, context.allocator)
		if error != nil {
			continue
		}
		code := string(content)
		uri := workspace.uri_from_path(path, context.allocator)
		testkit.notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 1, code}})
		tokens, answered := testkit.request_result(client, "textDocument/semanticTokens/full", lsp.Text_Document_Params{{uri}}, lsp.Semantic_Tokens)
		if !answered {
			fmt.println("no answer for", path)
			continue
		}
		ours := make(map[int]testkit.Marked_Range)
		for range in testkit.token_ranges(client, code, tokens.data) {
			ours[range.start] = range
		}
		for pairs in ([][]i32{exported.uses, exported.definitions}) {
			for i := 0; i < len(pairs); {
				offset := int(pairs[i])
				entities := make([dynamic]^export.Entity)
				for ; i < len(pairs) && int(pairs[i]) == offset; i += 2 {
					append(&entities, &answers.entities[pairs[i + 1]])
				}
				compare_name(&answers, path, code, offset, ours[offset] or_else {}, entities[:], total)
			}
		}
		testkit.notify(client, "textDocument/didClose", lsp.Text_Document_Params{{uri}})
	}
}

compare_name :: proc(answers: ^export.Semantics, path, code: string, offset: int, ours: testkit.Marked_Range, entities: []^export.Entity, total: ^Tally) {
	end := offset
	for end < len(code) && is_word(code[end]) {
		end += 1
	}
	name := code[offset:end]
	if name == "" || name == "_" || name == "true" || name == "false" || name == "nil" {
		return
	}
	total.names += 1
	entity := entities[len(entities) - 1]
	for candidate in entities {
		if accepts(answers, candidate, ours) {
			total.agreed += 1
			return
		}
	}
	if ours.label == "" {
		total.missing += 1
	}
	type := answers.types[entity.type] if entity.type >= 0 && entity.type < len(answers.types) else ""
	cause := fmt.aprintf("%s instead of %v %s", ours.label if ours.label != "" else "nothing", entity.kind, type if entity.kind == .Type && len(type) < 20 else "")
	place := total.disagreements[cause]
	if place == nil {
		place = new(Place)
		total.disagreements[strings.clone(cause)] = place
	}
	place.count += 1
	if len(place.examples) < 4 {
		line := strings.count(code[:offset], "\n") + 1
		append(&place.examples, fmt.aprintf("%s(%d) %s", path, line, name))
	}
}

accepts :: proc(answers: ^export.Semantics, entity: ^export.Entity, ours: testkit.Marked_Range) -> bool {
	switch entity.kind {
	case .Constant:
		return ours.label == "variable" && strings.contains(ours.message, "readonly") || ours.label == "enum_member"
	case .Field:
		return ours.label == "property"
	case .Parameter:
		return ours.label == "parameter"
	case .Variable:
		return ours.label == "variable"
	case .Type:
		switch ours.label {
		case "struct":
			return len(entity.fields) > 0 || entity.size >= 0
		case "type", "enum", "type_parameter":
			return true
		}
		return false
	case .Procedure, .Group, .Builtin:
		return ours.label == "function"
	case .Import, .Library:
		return ours.label == "namespace"
	case .Label:
		return ours.label == "label"
	case .Invalid, .Nil, .Asm:
		return true
	}
	return false
}

is_word :: proc(character: byte) -> bool {
	return character == '_' || character >= 0x80 || ('0' <= character && character <= '9') || ('a' <= character && character <= 'z') || ('A' <= character && character <= 'Z')
}

ask_compiler :: proc(directory: string) -> (answers: export.Semantics, problem: string) {
	output, error := os.create_temp_file("", "odinls-semantics-*", {})
	if error != nil {
		return {}, "could not create a temporary file"
	}
	path := strings.clone(os.name(output))
	os.close(output)
	defer os.remove(path)
	command := []string{"odin", "check", directory, "-no-entry-point", "-export-semantics:json", fmt.aprintf("-export-semantics-file:%s", path)}
	_, _, errors, run_error := os.process_exec({command = command}, context.allocator)
	if run_error != nil {
		return {}, "could not run the compiler"
	}
	content, read_error := os.read_entire_file(path, context.allocator)
	if read_error != nil || len(content) == 0 {
		return {}, fmt.aprintf("the compiler exported nothing: %s", string(errors)[:min(len(errors), 300)])
	}
	if export.unmarshal_semantics(content, &answers) != nil {
		return {}, "the export is unreadable"
	}
	return
}

root_of_compiler :: proc() -> string {
	_, output, _, error := os.process_exec({command = {"odin", "root"}}, context.allocator)
	if error != nil {
		fmt.eprintln("could not run the compiler")
		os.exit(1)
	}
	return strings.trim_space(string(output))
}
