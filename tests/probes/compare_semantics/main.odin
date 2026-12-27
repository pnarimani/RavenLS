package main

import "../../../src/workspace"
import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

@(private = "file")
Target :: enum {
	Darwin,
	Linux,
	Windows,
}

@(private = "file", rodata)
TARGET_NAMES := [Target]string {
	.Darwin  = "darwin_arm64",
	.Linux   = "linux_amd64",
	.Windows = "windows_amd64",
}

@(private = "file")
Recorded :: struct {
	package_name: string,
	differences:  [Target]int,
}

@(private = "file", rodata)
RECORDED := []Recorded {
	{"core:crypto/_aes/hw", {.Darwin = 33, .Linux = 0, .Windows = 0}},
	{"core:encoding/entity/example", {.Darwin = 3, .Linux = 3, .Windows = 3}},
	{"core:encoding/uuid", {.Darwin = 2, .Linux = 2, .Windows = 2}},
	{"core:hash/xxhash", {.Darwin = 1, .Linux = 1, .Windows = 1}},
	{"core:http/server/examples/static_files", {.Darwin = 2, .Linux = 2, .Windows = 2}},
	{"core:math", {.Darwin = 1, .Linux = 11, .Windows = 11}},
	{"core:math/big", {.Darwin = 10, .Linux = 10, .Windows = 10}},
	{"core:math/cmplx", {.Darwin = 10, .Linux = 10, .Windows = 10}},
	{"core:math/linalg", {.Darwin = 7, .Linux = 7, .Windows = 7}},
	{"core:math/linalg/glsl", {.Darwin = 5, .Linux = 5, .Windows = 5}},
	{"core:math/linalg/hlsl", {.Darwin = 5, .Linux = 5, .Windows = 5}},
	{"core:nbio", {.Darwin = 3, .Linux = 21, .Windows = 0}},
	{"core:net", {.Darwin = 0, .Linux = 14, .Windows = 0}},
	{"core:relative", {.Darwin = 4, .Linux = 4, .Windows = 4}},
	{"core:simd", {.Darwin = 1, .Linux = 1, .Windows = 1}},
	{"core:strconv", {.Darwin = 3, .Linux = 3, .Windows = 3}},
	{"core:sync/chan", {.Darwin = 2, .Linux = 2, .Windows = 2}},
	{"core:sys/android", {.Darwin = 0, .Linux = 6, .Windows = 0}},
	{"core:sys/darwin", {.Darwin = 0, .Linux = 3, .Windows = 11}},
	{"core:sys/windows", {.Darwin = 0, .Linux = 0, .Windows = 2}},
	{"core:testing", {.Darwin = 9, .Linux = 9, .Windows = 9}},
	{"vendor:android/java", {.Darwin = 0, .Linux = 23, .Windows = 0}},
	{"vendor:kb_text_shape", {.Darwin = 2, .Linux = 2, .Windows = 2}},
	{"vendor:microui", {.Darwin = 2, .Linux = 2, .Windows = 2}},
	{"vendor:sdl2", {.Darwin = 2, .Linux = 2, .Windows = 2}},
	{"vendor:sdl3", {.Darwin = 8, .Linux = 8, .Windows = 8}},
}

@(private = "file")
UNCOMPARABLE :: "core:dynlib/example"

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintln("usage: compare-semantics [-examples:<count>] [-target:<name>] <collection:package or directory> ...")
		os.exit(2)
	}
	examples := 2
	target := ""
	arguments := make([dynamic]string)
	for argument in os.args[1:] {
		switch {
		case strings.has_prefix(argument, "-examples:"):
			examples, _ = strconv.parse_int(argument[len("-examples:"):])
		case strings.has_prefix(argument, "-target:"):
			target = argument[len("-target:"):]
		case:
			append(&arguments, argument)
		}
	}
	root := root_of_compiler()
	total: semantics.Counts
	all := make([dynamic]semantics.Difference)
	reasons: [semantics.Reason]int
	failures := make([dynamic]string)
	if target == "" {
		target = workspace.host_target().name
	}
	project := testkit.create_directory(nil)
	defer testkit.remove_directory(project)
	testkit.write_file(project, workspace.CONFIG_NAME, fmt.aprintf(`{{"odin_root": %q, "target": %q}}`, root, target))
	resolver := testkit.open_resolver(project)
	fmt.printfln("%-40s %8s | %-35s | %-35s", "", "", "the same answer", "same or an accepted difference")
	fmt.printfln("%-40s %8s | %8s %8s %8s %8s | %8s %8s %8s %8s", "package", "names", "declared", "kind", "type", "value", "declared", "kind", "type", "value")
	for argument in arguments {
		directory, _ := strings.replace(argument, ":", "/", 1)
		path := argument if strings.has_prefix(argument, "/") else testkit.path_in(root, directory)
		report := semantics.compare_package(resolver, argument, path, target)
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
		free_all(context.temp_allocator)
		if report.problem != "" {
			fmt.printfln("%-40s %s", argument, report.problem)
			if argument != UNCOMPARABLE {
				append(&failures, fmt.aprintf("%s could not be compared", argument))
			}
			continue
		}
		print_counts(argument, report.counts)
		if allowed := recorded_differences(argument, target); len(report.differences) > allowed {
			append(&failures, fmt.aprintf("%s: %d differences, %d are recorded", argument, len(report.differences), allowed))
		}
		semantics.add_counts(&total, report.counts)
		append(&all, ..report.differences[:])
		for count, reason in report.accepted {
			reasons[reason] += count
		}
	}
	print_counts("total", total)
	fmt.println("\naccepted differences")
	for accepted, reason in semantics.ACCEPTED {
		fmt.printfln("%6d %s", reasons[reason], accepted.reason)
	}
	fmt.println("\nnot verified: the compiler exports no type if instances of a generic procedure disagree or none exists")
	fmt.printfln("%6d types", total.unverified[.Type])
	for group in semantics.group_differences(all[:], examples) {
		fmt.printfln("\n%6d %v: %s", group.count, group.aspect, group.cause)
		for example in group.examples {
			fmt.printfln("       %s %s\n         ours   %s\n         theirs %s", example.place, example.name, example.ours, example.theirs)
		}
	}
	if len(failures) > 0 {
		fmt.println("\nFAILED")
		for failure in failures {
			fmt.println(failure)
		}
		os.exit(1)
	}
}

recorded_differences :: proc(package_name, target: string) -> int {
	for recorded in RECORDED {
		if recorded.package_name != package_name {
			continue
		}
		for name, of in TARGET_NAMES {
			if name == target {
				return recorded.differences[of]
			}
		}
	}
	return 0
}

print_counts :: proc(name: string, counts: semantics.Counts) {
	fmt.printf("%-40s %8d |", name, counts.names)
	for aspect in semantics.Aspect {
		fmt.printf(" %7.2f%%", semantics.agreement(counts, aspect))
	}
	fmt.print(" |")
	for aspect in semantics.Aspect {
		fmt.printf(" %7.3f%%", semantics.rate(counts, aspect))
	}
	fmt.println()
}

root_of_compiler :: proc() -> string {
	_, output, _, error := os.process_exec({command = {"odin", "root"}}, context.allocator)
	if error != nil {
		fmt.eprintln("could not run the compiler")
		os.exit(1)
	}
	return strings.trim_space(string(output))
}
