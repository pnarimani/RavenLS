package main

import "../../../src/workspace"
import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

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
	project := testkit.create_directory(nil)
	defer testkit.remove_directory(project)
	testkit.write_file(project, workspace.CONFIG_NAME, fmt.aprintf(`{{"odin_root": %q, "target": %q}}`, root, target if target != "" else workspace.host_target().name))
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
			continue
		}
		print_counts(argument, report.counts)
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
