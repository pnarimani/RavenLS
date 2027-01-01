package bench

import generator "../tools/make_workspace"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"

Shape :: struct {
	packages, files, lines: int,
}

Place :: struct {
	document: string,
	text:     string,
	offset:   int,
}

Edits :: struct {
	anchor:     string,
	completion: [2]string,
	members:    [2]string,
	hover:      [2]string,
	hovered:    string,
	plain:      [2]string,
}

Workspace :: struct {
	name:       string,
	shape:      Maybe(Shape),
	document:   string,
	edits:      Edits,
	referenced: Place,
	created:    Place,
	start_runs: int,
}

@(private = "file")
GENERATED_EDITS := Edits {
	anchor     = "\tcounter_value := thing.count\n",
	completion = {"\tcounter_va", "\tcounter_v"},
	members    = {"\tthing.", "\tthing.c"},
	hover      = {"\t_ = p_0000.shared_total(1)", "\t_ = p_0000.shared_total(22)"},
	hovered    = "shared_total",
	plain      = {"\tvalue_a := 1", "\tvalue_a := 22"},
}

@(private = "file")
ODIN_EDITS := Edits {
	anchor     = "\tp.flags = flags\n",
	completion = {"\tfla", "\tfl"},
	members    = {"\tp.", "\tp.f"},
	hover      = {"\t_ = make_parser(data, spec)", "\t_ = make_parser(data, spec, true)"},
	hovered    = "make_parser",
	plain      = {"\tvalue_a := 1", "\tvalue_a := 22"},
}

@(private = "file")
GENERATED_CREATED := Place{"pkg_0000/file_00.odin", "Thing_0000_00_00 :: struct", 0}

@(private = "file")
GENERATED_REFERENCED := Place{generator.APP_FILE, "shared_total(counter_value)", 0}

WORKSPACES := []Workspace {
	{"small", Shape{20, 15, 200}, generator.APP_FILE, GENERATED_EDITS, GENERATED_REFERENCED, GENERATED_CREATED, 10},
	{"large", Shape{250, 20, 300}, generator.APP_FILE, GENERATED_EDITS, GENERATED_REFERENCED, GENERATED_CREATED, 10},
	{"huge", Shape{1000, 20, 300}, generator.APP_FILE, GENERATED_EDITS, GENERATED_REFERENCED, GENERATED_CREATED, 5},
	{"odin", nil, "core/encoding/json/unmarshal.odin", ODIN_EDITS, {"core/unicode/utf8/utf8.odin", "decode_rune_in_string ::", 0}, {"core/encoding/json/parser.odin", "Parser :: struct", 0}, 5},
}

find_workspace :: proc(name: string) -> (found: Workspace, ok: bool) {
	for candidate in WORKSPACES {
		if candidate.name == name {
			return candidate, true
		}
	}
	return
}

directory_of_workspace :: proc(chosen: Workspace) -> string {
	current, _ := os.get_working_directory(context.allocator)
	path, _ := os.join_path({current, FOLDER, chosen.name}, context.allocator)
	return workspace.canonical_path(path, context.allocator)
}

prepare :: proc(chosen: Workspace) -> bool {
	directory := fmt.aprintf("%s/%s", FOLDER, chosen.name)
	marker := marker_of(chosen)
	shape, is_generated := chosen.shape.?
	wanted := description_of(chosen)
	if written, error := os.read_entire_file(marker, context.temp_allocator); error == nil && string(written) == wanted {
		return true
	}
	fmt.eprintfln("preparing the %s workspace", chosen.name)
	if os.make_directory_all(FOLDER) != nil && !os.is_directory(FOLDER) {
		return false
	}
	if is_generated {
		generator.generate(directory, shape.packages, shape.files, shape.lines) or_return
	} else {
		copy_odin_repository(directory) or_return
	}
	return os.write_entire_file(marker, wanted) == nil
}

marker_of :: proc(chosen: Workspace) -> string {
	return fmt.aprintf("%s/%s/.prepared", FOLDER, chosen.name)
}

description_of :: proc(chosen: Workspace) -> string {
	shape, _ := chosen.shape.?
	return fmt.aprintf("%d %d %d %d %s", GENERATOR_VERSION, shape.packages, shape.files, shape.lines, compiler_version())
}

@(private = "file")
compiler_version :: proc() -> string {
	_, output, _, _ := os.process_exec({command = {"odin", "version"}}, context.allocator)
	return strings.trim_space(string(output))
}

@(private = "file")
GENERATOR_VERSION :: 1

@(private = "file")
copy_odin_repository :: proc(directory: string) -> bool {
	state, output, _, error := os.process_exec({command = {"odin", "root"}}, context.allocator)
	if error != nil || state.exit_code != 0 {
		return false
	}
	root := strings.trim_right(strings.trim_space(string(output)), "/")
	_ = os.remove_all(directory)
	if os.make_directory_all(directory) != nil {
		return false
	}
	for folder in ([]string{"base", "core", "vendor", "examples", "tests"}) {
		source, _ := os.join_path({root, folder}, context.allocator)
		if !os.is_directory(source) {
			continue
		}
		target, _ := os.join_path({directory, folder}, context.allocator)
		if os.copy_directory_all(target, source) != nil {
			return false
		}
	}
	current, _ := os.get_working_directory(context.allocator)
	copied, _ := os.join_path({current, directory}, context.allocator)
	config, _ := os.join_path({directory, workspace.CONFIG_NAME}, context.allocator)
	return os.write_entire_file(config, fmt.tprintf(`{{"odin_root": %q}}`, workspace.canonical_path(copied))) == nil
}
