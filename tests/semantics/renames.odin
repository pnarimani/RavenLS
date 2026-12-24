package semantics

import "../../src/index"
import "../../src/lsp"
import "../../src/request"
import "../../src/sema"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Rename_Report :: struct {
	names:        int,
	checks:       int,
	renamed:      int,
	reverted:     int,
	linked:       int,
	refused:      map[string]int,
	refused_back: map[string]int,
	problems:     [dynamic]string,
}

@(private = "file")
LIST_METHOD :: "test/listDeclarations"

@(private)
RENAME_METHODS := []request.Method{request.method(LIST_METHOD, list_declarations, speed = .Slow)}

start_for_renames :: proc(t: ^testing.T, directory: string) -> ^testkit.Client {
	options := testkit.default_options()
	features := slice.to_dynamic(options.features, context.temp_allocator)
	append(&features, request.Feature{methods = RENAME_METHODS})
	options.features = features[:]
	return testkit.start_server_in(t, directory, options)
}

@(private)
Step :: struct {
	path:      string,
	position:  lsp.Position,
	old_name:  string,
	new_name:  string,
	before:    map[string]string,
	is_linked: bool,
	edits:     map[string][]lsp.Text_Edit,
}

rename_and_back :: proc(t: ^testing.T, packages: []string, stride: int) -> (report: Rename_Report) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	for source in packages {
		copy_package(source, testkit.path_in(directory, os.base(source)))
	}
	testkit.configure_odin_root(directory, ODIN_ROOT)
	client := start_for_renames(t, directory)
	defer testkit.disconnect(client)

	paths := make([dynamic]string)
	original := make(map[string]string)
	for source in packages {
		collect_paths(testkit.path_in(directory, os.base(source)), os.base(source), &paths)
	}
	slice.sort(paths[:])
	for path in paths {
		original[path] = testkit.read_file(directory, path)
		testkit.open_document(client, path, original[path])
	}

	works_before := make(map[string]bool)
	for source in packages {
		for target in TARGETS {
			works_before[strings.concatenate({source, target})] = check_with_compiler(testkit.path_in(directory, os.base(source)), target) == ""
		}
	}

	steps := make([dynamic]Step)
	count := 0
	for path in paths {
		total := len(declarations_in(client, path))
		for i in 0 ..< total {
			count += 1
			if count % stride != 0 {
				continue
			}
			position := declarations_in(client, path)[i]
			report.names += 1
			old_name := name_in_document(client, path, position)
			step := Step{path, position, old_name, fmt.aprintf("renamed_%d", count), nil, false, nil}
			if apply_rename(client, &step, step.new_name, &report.refused) {
				report.renamed += 1
				append(&steps, step)
			}
		}
	}
	for path in paths {
		testkit.save_document(client, path)
	}
	for source in packages {
		for target in TARGETS {
			if !works_before[strings.concatenate({source, target})] {
				continue
			}
			report.checks += 1
			if problem := check_with_compiler(testkit.path_in(directory, os.base(source)), target); problem != "" {
				append(&report.problems, fmt.aprintf("%s does not compile for %s after %d renames: %s", os.base(source), target, report.renamed, problem))
			}
		}
	}
	#reverse for &step in steps {
		back := step
		if !apply_rename(client, &back, step.old_name, &report.refused_back) {
			for path, code in step.before {
				testkit.change_document(client, path, code)
			}
			continue
		}
		report.reverted += 1
		report.linked += int(step.is_linked)
		for path, code in step.before {
			if testkit.code_at(client, path) == code {
				continue
			}
			if !step.is_linked {
				append(&report.problems, fmt.aprintf("%s is different after %q was renamed to %q and back", path, step.old_name, step.new_name))
			}
			testkit.change_document(client, path, code)
		}
	}
	for path in paths {
		if testkit.code_at(client, path) != original[path] {
			append(&report.problems, fmt.aprintf("%s is different after everything was renamed back", path))
		}
	}
	return
}

@(private, rodata)
TARGETS := []string{"darwin_arm64", "linux_amd64", "windows_amd64", "js_wasm32"}

@(private = "file")
check_with_compiler :: proc(directory, target: string) -> string {
	_, _, errors, run_error := os.process_exec({command = {"odin", "check", directory, "-no-entry-point", fmt.aprintf("-target:%s", target)}}, context.allocator)
	if run_error != nil {
		return "could not run the compiler"
	}
	output := string(errors)
	return output[:min(len(output), 3000)] if strings.contains(output, "Error") else ""
}

@(private)
apply_rename :: proc(client: ^testkit.Client, step: ^Step, new_name: string, refused: ^map[string]int) -> bool {
	params := lsp.Rename_Params{{testkit.uri_in(client, step.path)}, step.position, new_name}
	answer, answered := testkit.wait_for_answer(client, testkit.send_request(client, "textDocument/rename", params), COMPARISON_TIMEOUT)
	if !answered || answer.error != "" {
		failure: struct {
			message: string,
		}
		lsp.decode(answer.error, &failure)
		refused[fmt.aprintf("%s: %s", step.old_name, failure.message)] += 1
		return false
	}
	edit: lsp.Workspace_Edit
	lsp.decode(answer.result, &edit)
	step.before = make(map[string]string)
	step.edits = make(map[string][]lsp.Text_Edit)
	step.is_linked ||= strings.contains(answer.result, "@(link_name=")
	for uri, edits in edit.changes {
		path := testkit.document_path(client, uri)
		step.before[path] = testkit.code_at(client, path)
		step.edits[path] = edits
		code, _ := text.apply_edits(step.before[path], edits, client.encoding)
		testkit.change_document(client, path, code)
		if path == step.path {
			step.position = moved_position(step.position, edits, new_name)
		}
	}
	return len(edit.changes) > 0
}

@(private = "file")
moved_position :: proc(position: lsp.Position, edits: []lsp.Text_Edit, new_name: string) -> lsp.Position {
	moved := position
	for edit in edits {
		if edit.range.start == position {
			added := strings.count(edit.new_text, "\n")
			moved.line += u32(added)
			if strings.has_prefix(edit.new_text, "@(link_name") && added == 0 {
				moved.character += u32(len(edit.new_text) - len(new_name))
			}
		} else if edit.range.start.line < position.line {
			moved.line += u32(strings.count(edit.new_text, "\n"))
		} else if edit.range.start.line == position.line && edit.range.start.character < position.character {
			moved.character += u32(len(edit.new_text)) - (edit.range.end.character - edit.range.start.character)
		}
	}
	return moved
}

@(private)
name_in_document :: proc(client: ^testkit.Client, path: string, position: lsp.Position) -> string {
	code := testkit.code_at(client, path)
	start := text.offset_at(code, text.line_starts(code, context.temp_allocator), position, client.encoding)
	end := start
	for end < len(code) && index.is_word_byte(code[end]) {
		end += 1
	}
	return strings.clone(code[start:end])
}

@(private)
declarations_in :: proc(client: ^testkit.Client, path: string) -> []lsp.Position {
	positions, _ := testkit.request_result(client, LIST_METHOD, lsp.Text_Document_Params{{testkit.uri_in(client, path)}}, []lsp.Position)
	return positions
}

@(private = "file")
list_declarations :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []lsp.Position {
	positions := make([dynamic]lsp.Position)
	for name in sema.names_in(&ctx.resolver, ctx.file) {
		if name.symbol != nil && sema.is_target(&ctx.resolver, name.symbol, {ctx.file.path, name.start}) && ctx.file.text[name.start:name.end] != "_" {
			append(&positions, request.range_of(ctx, ctx.file, name.start, name.end).start)
		}
	}
	return positions[:]
}

@(private)
copy_package :: proc(source, destination: string) {
	os.make_directory_all(destination)
	entries, _ := os.read_all_directory_by_path(source, context.allocator)
	for entry in entries {
		copied := testkit.path_in(destination, entry.name)
		if entry.type == .Directory {
			copy_package(entry.fullpath, copied)
			continue
		}
		content, _ := os.read_entire_file(entry.fullpath, context.allocator)
		_ = os.write_entire_file(copied, content)
	}
}

@(private)
collect_paths :: proc(directory, name: string, paths: ^[dynamic]string) {
	entries, _ := os.read_all_directory_by_path(directory, context.allocator)
	for entry in entries {
		path := strings.concatenate({name, "/", entry.name})
		if entry.type == .Directory {
			collect_paths(entry.fullpath, path, paths)
		} else if strings.has_suffix(entry.name, ".odin") {
			append(paths, path)
		}
	}
}
