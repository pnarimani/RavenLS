package semantics

import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:odin/tokenizer"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Taken_Report :: struct {
	names:    int,
	renamed:  int,
	checks:   int,
	refused:  map[string]int,
	problems: [dynamic]string,
}

@(private = "file")
Place :: struct {
	path:   string,
	offset: int,
}

@(private = "file")
Use :: struct {
	place, declared: Place,
}

@(private = "file")
NEARBY :: 400

rename_to_taken_names :: proc(t: ^testing.T, source: string, stride: int, seed := 0) -> (report: Taken_Report) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	name := os.base(source)
	copied := testkit.path_in(directory, name)
	copy_package(source, copied)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	client := start_for_renames(t, directory)
	defer testkit.disconnect(client)

	paths := make([dynamic]string)
	collect_paths(copied, name, &paths)
	slice.sort(paths[:])
	for path in paths {
		testkit.open_document(client, path, testkit.read_file(directory, path))
	}
	meanings: [dynamic]map[Use]bool
	targets: [dynamic]string
	for target in TARGETS {
		if meaning, problem := meaning_for(directory, copied, target); problem == "" {
			append(&meanings, meaning)
			append(&targets, target)
		}
	}

	count := seed
	for path in paths {
		for position in declarations_in(client, path) {
			count += 1
			if count % stride != 0 {
				continue
			}
			old_name := name_in_document(client, path, position)
			new_name := nearby_name(client, path, text.offset_at(testkit.code_at(client, path), text.line_starts(testkit.code_at(client, path)), position, client.encoding), old_name, count)
			if new_name == "" {
				continue
			}
			report.names += 1
			step := Step{path, position, old_name, new_name, nil, false, nil}
			if !apply_rename(client, &step, new_name, &report.refused) {
				continue
			}
			report.renamed += 1
			for changed in step.before {
				testkit.write_file(directory, changed, testkit.code_at(client, changed))
			}
			for target, i in targets {
				report.checks += 1
				after, problem := meaning_for(directory, copied, target)
				if problem == "" {
					problem = difference_between(client, &step, meanings[i], after)
				}
				if problem != "" {
					append(&report.problems, fmt.aprintf("%s: %q renamed to %q, %s: %s", place_in(path, position.line), old_name, new_name, target, problem))
					break
				}
			}
			for changed, code in step.before {
				testkit.write_file(directory, changed, code)
				testkit.change_document(client, changed, code)
			}
		}
	}
	return
}

@(private = "file")
place_in :: proc(path: string, line: u32) -> string {
	return fmt.aprintf("%s:%d", path, line + 1)
}

@(private = "file")
nearby_name :: proc(client: ^testkit.Client, path: string, offset: int, old_name: string, choice: int) -> string {
	code := testkit.code_at(client, path)
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code, "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	names := make([dynamic]string, context.temp_allocator)
	for {
		token := tokenizer.scan(&scanner)
		if token.kind == .EOF || token.pos.offset > offset + NEARBY {
			break
		}
		if token.kind == .Ident && token.pos.offset > offset - NEARBY && token.text != old_name && token.text != "_" && !slice.contains(names[:], token.text) {
			append(&names, token.text)
		}
	}
	return strings.clone(names[(choice * 7919) % len(names)]) if len(names) > 0 else ""
}

@(private = "file")
meaning_for :: proc(root, directory, target: string) -> (meaning: map[Use]bool, problem: string) {
	exported, export_problem := ask_compiler(directory, target, &problem)
	if problem == "" {
		problem = export_problem
	}
	if problem != "" {
		return
	}
	meaning = make(map[Use]bool)
	for file in exported.exported {
		path := path_below(root, exported.files[file.file])
		for i := 0; i < len(file.uses); i += 2 {
			entity := exported.entities[file.uses[i + 1]]
			declared := Place{path_below(root, exported.files[entity.file]), entity.offset} if entity.file >= 0 else Place{entity.name, -1}
			if entity.kind == .Import {
				declared = {"import", -1}
			}
			meaning[{{path, int(file.uses[i])}, declared}] = true
		}
	}
	return
}

@(private = "file")
path_below :: proc(root, path: string) -> string {
	found := strings.index(path, os.base(root))
	return testkit.slashed(path[found + len(os.base(root)) + 1:] if found >= 0 else path, context.temp_allocator)
}

@(private = "file")
difference_between :: proc(client: ^testkit.Client, step: ^Step, before, after: map[Use]bool) -> string {
	moves := moved_texts(client, step)
	for use in before {
		moved := Use{moved_place(moves, step, use.place), moved_place(moves, step, use.declared)}
		if moved not_in after {
			return fmt.aprintf("the name at %s means something else", describe_place(step, use.place))
		}
	}
	if len(before) != len(after) {
		return "there are other names than before"
	}
	return ""
}

@(private = "file")
describe_place :: proc(step: ^Step, place: Place) -> string {
	code, is_changed := step.before[place.path]
	if !is_changed {
		return fmt.aprintf("%s, offset %d", place.path, place.offset)
	}
	return place_in(place.path, u32(strings.count(code[:place.offset], "\n")))
}

@(private = "file")
Moved_Text :: struct {
	start, end, length: int,
}

@(private = "file")
moved_texts :: proc(client: ^testkit.Client, step: ^Step) -> map[string][]Moved_Text {
	moved := make(map[string][]Moved_Text)
	for path, code in step.before {
		lines := text.line_starts(code)
		edits := make([]Moved_Text, len(step.edits[path]))
		for edit, i in step.edits[path] {
			edits[i] = {text.offset_at(code, lines, edit.range.start, client.encoding), text.offset_at(code, lines, edit.range.end, client.encoding), len(edit.new_text)}
		}
		moved[path] = edits
	}
	return moved
}

@(private = "file")
moved_place :: proc(moves: map[string][]Moved_Text, step: ^Step, place: Place) -> Place {
	moved := place.offset
	for edit in moves[place.path] {
		if edit.start < place.offset {
			moved += edit.length - (edit.end - edit.start)
		} else if edit.start == place.offset && edit.end > edit.start {
			moved += edit.length - len(step.new_name)
		}
	}
	return {place.path, moved}
}
