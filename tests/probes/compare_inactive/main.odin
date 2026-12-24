package main

import "../../../src/sema"
import "../../../src/snapshot"
import "../../../src/workspace"
import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

Counts :: struct {
	files, excluded, branches, wrong, missed: int,
}

main :: proc() {
	if len(os.args) < 3 {
		fmt.eprintln("usage: compare-inactive <target> [compiler flag] ... <directory below the Odin installation or absolute> ...")
		os.exit(2)
	}
	target := os.args[1]
	root := root_of_compiler()
	project := testkit.create_directory(nil)
	defer testkit.remove_directory(project)
	testkit.write_file(project, workspace.CONFIG_NAME, fmt.aprintf(`{{"odin_root": %q, "target": %q}}`, root, target))
	resolver := testkit.open_resolver(project)
	total: Counts
	fmt.println("target", target, "compiler flags", os.args[2:][:flag_count()])
	fmt.printfln("%-32s %6s %8s %8s %8s %8s", "package", "files", "excluded", "branches", "wrong", "missed")
	flags := make([dynamic]string)
	for argument in os.args[2:] {
		if strings.has_prefix(argument, "-") {
			append(&flags, argument)
			continue
		}
		directory := argument if filepath.is_abs(argument) else testkit.path_in(root, argument)
		answers, problem := semantics.ask_compiler(directory, target, flags = flags[:])
		if problem != "" {
			fmt.println(argument, problem)
			continue
		}
		compiled := make(map[string]map[int]bool)
		for exported in answers.exported {
			names := make(map[int]bool)
			for pairs in ([][]i32{exported.uses, exported.definitions}) {
				for i := 0; i < len(pairs); i += 2 {
					names[int(pairs[i])] = true
				}
			}
			compiled[answers.files[exported.file]] = names
		}
		counts: Counts
		examples := make([dynamic]string)
		paths, _ := filepath.glob(testkit.path_in(directory, "*.odin"))
		for path in paths {
			file := snapshot.hold_file(&resolver.files, path)
			if file == nil {
				continue
			}
			counts.files += 1
			spans, _ := sema.inactive_code(&resolver.session, file)
			names, is_compiled := compiled[path]
			if len(spans) == 1 && spans[0].start == 0 {
				counts.excluded += 1
				if is_compiled {
					counts.wrong += 1
					append(&examples, fmt.aprintf("%s is greyed but compiled", path))
				}
				continue
			}
			if !is_compiled {
				append(&examples, fmt.aprintf("%s is not compiled but not greyed", path))
				counts.missed += 1
				continue
			}
			counts.branches += len(spans)
			for span in spans {
				for offset in names {
					if offset >= span.start && offset < span.end {
						counts.wrong += 1
						line := strings.count(file.text[:offset], "\n") + 1
						append(&examples, fmt.aprintf("%s(%d) is greyed but compiled", path, line))
						break
					}
				}
			}
		}
		fmt.printfln("%-32s %6d %8d %8d %8d %8d", argument, counts.files, counts.excluded, counts.branches, counts.wrong, counts.missed)
		for example, i in examples {
			if i < 5 {
				fmt.println("      ", example)
			}
		}
		total.files += counts.files
		total.excluded += counts.excluded
		total.branches += counts.branches
		total.wrong += counts.wrong
		total.missed += counts.missed
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
		free_all(context.temp_allocator)
	}
	fmt.printfln("%-32s %6d %8d %8d %8d %8d", "total", total.files, total.excluded, total.branches, total.wrong, total.missed)
}

flag_count :: proc() -> (count: int) {
	for count < len(os.args) - 2 && strings.has_prefix(os.args[2 + count], "-") {
		count += 1
	}
	return
}

root_of_compiler :: proc() -> string {
	_, output, _, error := os.process_exec({command = {"odin", "root"}}, context.allocator)
	if error != nil {
		fmt.eprintln("could not run the compiler")
		os.exit(1)
	}
	return strings.trim_right(strings.trim_space(string(output)), "/")
}
