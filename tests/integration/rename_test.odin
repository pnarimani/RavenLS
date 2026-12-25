package integration_tests

import "../semantics"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
Recorded_Renames :: struct {
	package_name: string,
	stride:       int,
	refused:      int,
	refused_back: int,
}

@(private = "file", rodata)
RECORDED := []Recorded_Renames {
	{"core:encoding/csv", 10, 1, 1},
	{"core:encoding/json", 80, 1, 2},
	{"core:text/regex", 60, 1, 1},
}

@(test)
renamed_packages_compile_and_can_be_renamed_back :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in RECORDED {
		folder, _ := strings.replace(recorded.package_name, ":", "/", 1)
		directory := testkit.path_in(ODIN_ROOT, folder)
		if !testing.expectf(t, os.is_directory(directory), "%s does not exist", directory) {
			continue
		}
		report := semantics.rename_and_back(t, {directory}, recorded.stride)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.package_name, problem)
		}
		testing.expectf(t, report.renamed > 0 && report.names == report.renamed + total_of(report.refused), "%s: %d names, %d renamed", recorded.package_name, report.names, report.renamed)
		testing.expectf(t, total_of(report.refused) <= recorded.refused, "%s: %d renames refused, %d are recorded: %v", recorded.package_name, total_of(report.refused), recorded.refused, report.refused)
		testing.expectf(t, total_of(report.refused_back) <= recorded.refused_back, "%s: %d names could not be renamed back, %d are recorded: %v", recorded.package_name, total_of(report.refused_back), recorded.refused_back, report.refused_back)
	}
}

@(private = "file")
Taken_Names :: struct {
	package_name: string,
	stride:       int,
	renamed:      int,
}

@(private = "file", rodata)
TAKEN := []Taken_Names {
	{"core:encoding/csv", 6, 5},
	{"core:text/regex", 40, 5},
	{"core:thread", 20, 5},
}

@(test)
names_that_are_taken_are_refused_or_keep_every_meaning :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in TAKEN {
		folder, _ := strings.replace(recorded.package_name, ":", "/", 1)
		report := semantics.rename_to_taken_names(t, testkit.path_in(ODIN_ROOT, folder), recorded.stride)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.package_name, problem)
		}
		testing.expectf(t, report.renamed >= recorded.renamed && report.checks > report.renamed, "%s: only %d of %d names are renamed, with %d checks: %v", recorded.package_name, report.renamed, report.names, report.checks, report.refused)
	}
}

@(private = "file")
total_of :: proc(refused: map[string]int) -> (total: int) {
	for _, count in refused {
		total += count
	}
	return
}

@(test)
renaming_from_one_program_reaches_the_variants_of_every_program :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, `
=== game/main.odin
package game

import "../lib"

main :: proc() { _ = lib.cho<|>sen() }
=== tool/main.odin
package tool

import "../lib"

main :: proc() { _ = lib.chosen() }
=== lib/aaa.odin
#+build-project-name tool
package lib

chosen :: proc() -> string { return "" }
=== lib/mine.odin
#+build-project-name game
package lib

chosen :: proc() -> int { return 1 }
`)
	defer testkit.stop_server(client)
	testkit.expect_hover(client, `
=== game/main.odin
package game

import "../lib"

main :: proc() { _ = lib.cho<|>sen() }
`, "chosen :: proc() -> int")
	testkit.expect_rename(client, "picked", `
=== game/main.odin
 package game

 import "../lib"

-main :: proc() { _ = lib.cho<|>sen() }
+main :: proc() { _ = lib.picked() }
=== tool/main.odin
 package tool

 import "../lib"

-main :: proc() { _ = lib.chosen() }
+main :: proc() { _ = lib.picked() }
=== lib/aaa.odin
 #+build-project-name tool
 package lib

-chosen :: proc() -> string { return "" }
+picked :: proc() -> string { return "" }
=== lib/mine.odin
 #+build-project-name game
 package lib

-chosen :: proc() -> int { return 1 }
+picked :: proc() -> int { return 1 }
`)
}
