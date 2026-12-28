package make_workspace

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

SHARED_NAME :: "shared_total"
SHARED_FILES :: 50
APP_FILE :: "app/main.odin"
APP_LINES :: 2000

@(private = "file")
UNIT_LINES :: 16

main :: proc() {
	if len(os.args) != 5 {
		fmt.eprintln("usage: make-workspace <packages> <files per package> <lines per file> <name>")
		os.exit(2)
	}
	packages, has_packages := strconv.parse_int(os.args[1])
	files, has_files := strconv.parse_int(os.args[2])
	lines, has_lines := strconv.parse_int(os.args[3])
	if !has_packages || !has_files || !has_lines || packages < 2 || files < 1 || lines < 1 {
		fmt.eprintln("make-workspace: the counts must be numbers, with at least two packages")
		os.exit(2)
	}
	name := os.args[4]
	if name == "" || name == "." || name == ".." || strings.contains_any(name, `/\`) {
		fmt.eprintln("make-workspace: the name must be a plain folder name")
		os.exit(2)
	}
	directory, _ := os.join_path({"bin", "bench", name}, context.allocator)
	if !generate(directory, packages, files, lines) {
		fmt.eprintfln("make-workspace: could not write %s", directory)
		os.exit(1)
	}
}

generate :: proc(directory: string, packages, files_per_package, lines_per_file: int) -> bool {
	_ = os.remove_all(directory)
	builder := strings.builder_make()
	defer strings.builder_destroy(&builder)
	shared_left := SHARED_FILES
	users_per_package := max(1, (SHARED_FILES + packages - 2) / (packages - 1))
	for package_index in 0 ..< packages {
		folder := fmt.tprintf("%s/pkg_%04d", directory, package_index)
		if os.make_directory_all(folder) != nil {
			return false
		}
		imports, import_count := imports_of(package_index)
		for file_index in 0 ..< files_per_package {
			uses_shared := package_index > 0 && file_index < users_per_package && shared_left > 0
			if uses_shared {
				shared_left -= 1
			}
			strings.builder_reset(&builder)
			write_file(&builder, package_index, file_index, imports[:import_count], lines_per_file, uses_shared)
			path := fmt.tprintf("%s/file_%02d.odin", folder, file_index)
			if os.write_entire_file(path, strings.to_string(builder)) != nil {
				return false
			}
		}
		free_all(context.temp_allocator)
	}
	if os.make_directory_all(fmt.tprintf("%s/app", directory)) != nil {
		return false
	}
	strings.builder_reset(&builder)
	write_app(&builder, packages)
	return os.write_entire_file(fmt.tprintf("%s/%s", directory, APP_FILE), strings.to_string(builder)) == nil
}

@(private = "file")
imports_of :: proc(package_index: int) -> (imports: [3]int, count: int) {
	if package_index == 0 {
		return
	}
	for candidate in ([3]int{0, package_index - 1, package_index / 2}) {
		is_known := candidate >= package_index
		for known in imports[:count] {
			is_known ||= known == candidate
		}
		if !is_known {
			imports[count] = candidate
			count += 1
		}
	}
	return
}

@(private = "file")
write_file :: proc(builder: ^strings.Builder, package_index, file_index: int, imports: []int, line_count: int, uses_shared: bool) {
	fmt.sbprintfln(builder, "package pkg_%04d", package_index)
	fmt.sbprintln(builder)
	fmt.sbprintln(builder, `import "core:fmt"`)
	for imported in imports {
		fmt.sbprintfln(builder, `import p_%04d "../pkg_%04d"`, imported, imported)
	}
	fmt.sbprintln(builder)
	written := 4 + len(imports)
	if package_index == 0 && file_index == 0 {
		fmt.sbprintfln(builder, "%s :: proc(amount: int) -> int {{\n\treturn amount * 2\n}}\n", SHARED_NAME)
		written += 4
	}
	if uses_shared {
		fmt.sbprintfln(builder, "shared_use_%02d :: proc() -> int {{\n\treturn p_0000.%s(%d)\n}}\n", file_index, SHARED_NAME, file_index)
		written += 4
	}
	used := make([]bool, len(imports), context.temp_allocator)
	for unit := 0; unit == 0 || written + UNIT_LINES <= line_count; unit += 1 {
		name := fmt.tprintf("%04d_%02d_%02d", package_index, file_index, unit)
		fmt.sbprintfln(builder, "Kind_%s :: enum {{\n\tFirst,\n\tSecond,\n}}\n", name)
		fmt.sbprintfln(builder, "Thing_%s :: struct {{\n\tcount: int,\n\tlabel: string,\n\tkind:  Kind_%s,\n}}\n", name, name)
		fmt.sbprintfln(builder, "update_%s :: proc(thing: ^Thing_%s, amount: int) -> int {{", name, name)
		fmt.sbprintln(builder, "\ttotal := amount")
		fmt.sbprintln(builder, "\tfor index in 0 ..< amount {")
		fmt.sbprintln(builder, "\t\ttotal += index + thing.count")
		fmt.sbprintln(builder, "\t}")
		fmt.sbprintln(builder, "\tfmt.println(thing.label, total)")
		if unit < len(imports) {
			imported := imports[unit]
			used[unit] = true
			fmt.sbprintfln(builder, "\tother: p_%04d.Thing_%04d_00_00", imported, imported)
			fmt.sbprintfln(builder, "\ttotal += p_%04d.update_%04d_00_00(&other, 1)", imported, imported)
		} else {
			fmt.sbprintln(builder, "\tthing.kind = .Second")
			fmt.sbprintln(builder, "\tthing.count = total")
		}
		fmt.sbprintln(builder, "\treturn total")
		fmt.sbprintln(builder, "}\n")
		written += UNIT_LINES + 6
	}
	for imported, i in imports {
		if !used[i] {
			fmt.sbprintfln(builder, "Also_%04d_%02d_%04d :: p_%04d.Thing_%04d_00_00", package_index, file_index, imported, imported, imported)
		}
	}
}

@(private = "file")
write_app :: proc(builder: ^strings.Builder, packages: int) {
	imported := [3]int{0, packages / 2, packages - 1}
	fmt.sbprintln(builder, "package app\n")
	fmt.sbprintln(builder, `import "core:fmt"`)
	for index, i in imported {
		if i == 0 || imported[i - 1] != index {
			fmt.sbprintfln(builder, `import p_%04d "../pkg_%04d"`, index, index)
		}
	}
	fmt.sbprintln(builder)
	written := 8
	for unit := 0; written < APP_LINES; unit += 1 {
		index := imported[unit % len(imported)]
		fmt.sbprintfln(builder, "step_%03d :: proc(limit: int) -> int {{", unit)
		fmt.sbprintfln(builder, "\tthing: p_%04d.Thing_%04d_00_00", index, index)
		fmt.sbprintln(builder, "\ttotal := 0")
		fmt.sbprintln(builder, "\tfor turn in 0 ..< limit {")
		fmt.sbprintfln(builder, "\t\ttotal += p_%04d.update_%04d_00_00(&thing, turn)", index, index)
		fmt.sbprintln(builder, "\t}")
		fmt.sbprintln(builder, "\tfmt.println(thing.label, thing.kind, total)")
		fmt.sbprintln(builder, "\treturn total")
		fmt.sbprintln(builder, "}\n")
		written += 10
	}
	fmt.sbprintln(builder, "scratch :: proc() {")
	fmt.sbprintfln(builder, "\tthing: p_%04d.Thing_%04d_00_00", imported[1], imported[1])
	fmt.sbprintln(builder, "\tcounter_value := thing.count")
	fmt.sbprintfln(builder, "\t_ = p_0000.%s(counter_value)", SHARED_NAME)
	fmt.sbprintln(builder, "\tfmt.println(counter_value)")
	fmt.sbprintln(builder, "}\n")
	fmt.sbprintln(builder, "main :: proc() {\n\tscratch()\n}")
}
