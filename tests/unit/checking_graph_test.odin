package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/services/checking"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
Trial_Workspace :: struct {
	t:                         ^testing.T,
	directory:                 string,
	files, settings, listings: arenas.Pool,
	sources:                   workspace.Sources,
	view:                      ^snapshot.View,
	open:                      [dynamic]^syntax.File,
	conflicts:                 []string,
	graph:                     checking.Graph,
}

@(private = "file")
open_workspace :: proc(trial: ^Trial_Workspace, t: ^testing.T, source: string) {
	context.allocator = context.temp_allocator
	project, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	trial.t = t
	trial.directory = testkit.create_directory(project)
	trial.open = make([dynamic]^syntax.File)
	arenas.init(&trial.files, syntax.ARENA_LIMITS)
	arenas.init(&trial.settings, workspace.SETTINGS_ARENA_LIMITS)
	arenas.init(&trial.listings, workspace.LISTINGS_ARENA_LIMITS)
	workspace.init_sources(&trial.sources, &trial.files)
	checking.init_graph(&trial.graph)
	show_workspace(trial)
}

@(private = "file")
show_workspace :: proc(trial: ^Trial_Workspace) {
	if trial.view != nil {
		snapshot.release(trial.view)
	}
	settings := workspace.load_settings(&trial.settings, {trial.directory})
	defer workspace.release_settings(settings)
	paths := make([]string, len(trial.open), context.temp_allocator)
	for file, i in trial.open {
		paths[i] = file.path
	}
	listings := workspace.create_listings(&trial.listings, settings.target, paths)
	defer workspace.release_listings(listings)
	trial.view = snapshot.create({settings = settings, open_files = trial.open[:], listings = listings, sources = &trial.sources}, context.temp_allocator)
}

@(private = "file")
close_workspace :: proc(trial: ^Trial_Workspace) {
	checking.destroy_graph(&trial.graph)
	snapshot.release(trial.view)
	for file in trial.open {
		syntax.release(file)
	}
	workspace.destroy_sources(&trial.sources)
	arenas.destroy(&trial.files)
	arenas.destroy(&trial.settings)
	arenas.destroy(&trial.listings)
	testkit.remove_directory(trial.directory)
}

@(private = "file")
path_of :: proc(trial: ^Trial_Workspace, path: string) -> string {
	full := testkit.path_in(trial.directory, path, context.temp_allocator)
	return workspace.canonical_path(full, context.temp_allocator)
}

@(private = "file")
close_file :: proc(trial: ^Trial_Workspace, path: string) {
	for file, i in trial.open {
		if file.path == path_of(trial, path) {
			syntax.release(file)
			unordered_remove(&trial.open, i)
			break
		}
	}
}

@(private = "file")
type :: proc(trial: ^Trial_Workspace, path, code: string) -> checking.Change {
	close_file(trial, path)
	append(&trial.open, syntax.create(&trial.files, path_of(trial, path), 1, code))
	show_workspace(trial)
	return checking.update_file(&trial.graph, trial.view, path_of(trial, path), true)
}

@(private = "file")
open_saved :: proc(trial: ^Trial_Workspace, path: string) -> checking.Change {
	context.allocator = context.temp_allocator
	return type(trial, path, testkit.read_file(trial.directory, path))
}

@(private = "file")
check_everything :: proc(trial: ^Trial_Workspace, broken: []string = nil) -> string {
	context.allocator = context.temp_allocator
	checks := make([dynamic]string)
	is_complete := false
	for {
		check, has_work := checking.next_check(&trial.graph, trial.view, {.Several_Packages})
		if !has_work {
			if is_complete {
				break
			}
			is_complete = checking.complete_graph(&trial.graph, trial.view)
			continue
		}
		if len(checks) > 100 {
			break
		}
		names := make([dynamic]string)
		for name in check.packages {
			append(&names, inside(trial, name))
		}
		if check.single_file != "" {
			append(&names, inside(trial, check.single_file))
		}
		append(&checks, strings.join(names[:], " "))
		conflicts := make([dynamic]string)
		for name in trial.conflicts {
			append(&conflicts, path_of(trial, name))
		}
		if checking.separate_programs(&trial.graph, trial.view, check, conflicts[:]) {
			continue
		}
		broken_paths := make([dynamic]string)
		for name in broken {
			append(&broken_paths, path_of(trial, name))
		}
		checking.finish_check(&trial.graph, check, broken_paths[:])
	}
	return strings.join(checks[:], ", ")
}

@(private = "file")
inside :: proc(trial: ^Trial_Workspace, path: string) -> string {
	relative := strings.trim_prefix(testkit.slashed(path, context.temp_allocator), testkit.slashed(path_of(trial, ""), context.temp_allocator))
	return "." if relative == "" else strings.trim_prefix(relative, "/")
}

@(private = "file")
LAYERS :: `
=== engine/engine.odin
package engine
=== game/game.odin
package game
import "../engine"
=== app/app.odin
package app
import "../game"
=== tools/tools.odin
package tools
`

@(test)
opening_a_saved_file_checks_only_its_package_once :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	testing.expect_value(t, open_saved(&trial, "engine/engine.odin"), checking.Change.None)
	testing.expect_value(t, check_everything(&trial), "engine")
	open_saved(&trial, "engine/engine.odin")
	testing.expect_value(t, check_everything(&trial), "")
}

@(test)
an_edit_also_checks_everything_that_imports_the_package :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	testing.expect_value(t, type(&trial, "engine/engine.odin", "package engine\nx := 1\n"), checking.Change.Changed)
	testing.expect_value(t, check_everything(&trial), "engine, game app")
	testing.expect_value(t, type(&trial, "engine/engine.odin", "package engine\nx := 1\n"), checking.Change.None)
	testing.expect_value(t, check_everything(&trial), "")
	type(&trial, "game/game.odin", "package game\n")
	testing.expect_value(t, check_everything(&trial), "game, app")
	type(&trial, "engine/engine.odin", "package engine\nx := 2\n")
	testing.expect_value(t, check_everything(&trial), "engine")
}

@(test)
the_edited_package_is_checked_before_the_workspace_is_known :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	stop: cancellation.Token
	cancellation.cancel(&stop)
	type(&trial, "engine/engine.odin", "package engine\nx := 1\n")
	testing.expect(t, !checking.complete_graph(&trial.graph, trial.view, &stop))
	testing.expect(t, checking.find_node(&trial.graph, path_of(&trial, "app")) == nil)
	check, has_work := checking.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect(t, has_work)
	testing.expect_value(t, len(check.packages), 1)
	checking.finish_check(&trial.graph, check, nil)
	type(&trial, "engine/engine.odin", "package engine\nx := 2\n")
	testing.expect_value(t, check_everything(&trial), "engine, game app")
	testing.expect_value(t, check_everything(&trial), "")
}

@(test)
a_change_on_disk_checks_the_package_and_its_importers :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	open_saved(&trial, "app/app.odin")
	testing.expect_value(t, check_everything(&trial), "app")
	testkit.write_file(trial.directory, "game/game.odin", "package game\nx := 1\n")
	show_workspace(&trial)
	testing.expect_value(t, checking.update_file(&trial.graph, trial.view, path_of(&trial, "game/game.odin"), true), checking.Change.Changed)
	testing.expect_value(t, check_everything(&trial), "app, game")
	testing.expect_value(t, checking.update_file(&trial.graph, trial.view, path_of(&trial, "game/game.odin"), true), checking.Change.None)
}

@(test)
a_deleted_file_is_gone_and_its_importers_are_checked :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	open_saved(&trial, "game/game.odin")
	check_everything(&trial)
	_ = os.remove(path_of(&trial, "engine/engine.odin"))
	show_workspace(&trial)
	testing.expect_value(t, checking.update_file(&trial.graph, trial.view, path_of(&trial, "engine/engine.odin"), true), checking.Change.Removed)
	testing.expect_value(t, check_everything(&trial), "game, app")
}

@(test)
broken_code_does_not_hide_the_errors_of_other_packages :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	type(&trial, "tools/tools.odin", "package tools\nx := 1\n")
	type(&trial, "engine/engine.odin", "package engine\nx := \n")
	testing.expect_value(t, check_everything(&trial), "tools, engine, game app")
}

@(test)
packages_are_checked_again_without_one_that_turns_out_broken :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	open_saved(&trial, "app/app.odin")
	open_saved(&trial, "tools/tools.odin")
	testing.expect_value(t, check_everything(&trial, broken = {"game/game.odin"}), "app tools, tools, app")
}

@(test)
open_packages_without_an_error_of_their_own_are_checked_alone :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	open_saved(&trial, "app/app.odin")
	open_saved(&trial, "game/game.odin")
	open_saved(&trial, "engine/engine.odin")
	testing.expect_value(t, check_everything(&trial, broken = {"engine/engine.odin"}), "app engine game, app, game")
	testing.expect_value(t, check_everything(&trial, broken = {"engine/engine.odin"}), "")
}

@(test)
an_error_in_a_library_file_does_not_repeat_the_check_forever :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	open_saved(&trial, "tools/tools.odin")
	testing.expect_value(t, check_everything(&trial, broken = {"/odin/core/fmt/fmt.odin"}), "tools")
}

@(private = "file")
SCRIPTS :: `
=== scripts/build.odin
package main
main :: proc() {}
=== scripts/clean.odin
package main
main :: proc() {}
=== mixed/one.odin
package one
=== mixed/two.odin
package two
=== game/game.odin
package game
main :: proc() {}
`

@(test)
independent_programs_in_one_folder_are_checked_file_by_file :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, SCRIPTS)
	defer close_workspace(&trial)
	trial.conflicts = {"scripts/clean.odin", "mixed/one.odin"}
	open_saved(&trial, "scripts/build.odin")
	testing.expect_value(t, check_everything(&trial), "scripts, scripts/build.odin")
	open_saved(&trial, "scripts/clean.odin")
	open_saved(&trial, "mixed/two.odin")
	testing.expect_value(t, check_everything(&trial), "mixed, mixed/two.odin, scripts/clean.odin")
	testing.expect_value(t, check_everything(&trial), "")
	type(&trial, "scripts/clean.odin", "package main\nmain :: proc() { }\n")
	testing.expect_value(t, check_everything(&trial), "scripts/build.odin, scripts/clean.odin")
}

@(test)
folders_that_only_look_like_scripts_are_checked_as_packages :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, SCRIPTS)
	defer close_workspace(&trial)
	open_saved(&trial, "scripts/build.odin")
	testing.expect_value(t, check_everything(&trial), "scripts")
	trial.conflicts = {"game/game.odin"}
	type(&trial, "game/new.odin", "package game\nmain :: proc() {}\n")
	testing.expect_value(t, check_everything(&trial), "game")
	testkit.write_file(trial.directory, "game/new.odin", "package game\nmain :: proc() {}\n")
	type(&trial, "game/new.odin", "package game\nmain :: proc() { }\n")
	testing.expect_value(t, check_everything(&trial), "game")
}

@(test)
scripts_that_become_a_package_are_checked_together :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, SCRIPTS)
	defer close_workspace(&trial)
	trial.conflicts = {"scripts/clean.odin"}
	open_saved(&trial, "scripts/build.odin")
	testing.expect_value(t, check_everything(&trial), "scripts, scripts/build.odin")
	trial.conflicts = nil
	type(&trial, "scripts/build.odin", "package main\n")
	testing.expect_value(t, check_everything(&trial), "scripts")
}

@(test)
a_folder_that_vanished_is_not_checked :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	open_saved(&trial, "app/app.odin")
	type(&trial, "tools/tools.odin", "package tools\nx := 1\n")
	testkit.remove_directory(path_of(&trial, "tools"))
	testing.expect_value(t, check_everything(&trial), "app")
}

@(test)
files_for_other_targets_and_ignored_files_are_not_checked :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, `
=== ravenls.json
{"target": "linux_amd64"}
=== game/sound_windows.odin
package game
=== game/ignored.odin
#+build ignore
package other
=== game/tagged.odin
#+build darwin
package game
`)
	defer close_workspace(&trial)
	open_saved(&trial, "game/sound_windows.odin")
	open_saved(&trial, "game/ignored.odin")
	open_saved(&trial, "game/tagged.odin")
	testing.expect_value(t, check_everything(&trial), "")
	type(&trial, "game/tagged.odin", "#+build linux\npackage game\n")
	testing.expect_value(t, check_everything(&trial), "game")
}

@(test)
files_for_other_targets_and_other_projects_are_not_checked :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, `
=== game/mine.odin
#+build-project-name game
package game
=== game/other.odin
#+build-project-name other
package game
=== game/negated.odin
#+build-project-name !other
package game
=== game/excluded.odin
#+build-project-name !game
package game
`)
	defer close_workspace(&trial)
	open_saved(&trial, "game/other.odin")
	open_saved(&trial, "game/excluded.odin")
	testing.expect_value(t, check_everything(&trial), "")
	type(&trial, "game/other.odin", "#+build-project-name game\npackage game\n")
	testing.expect_value(t, check_everything(&trial), "game")
}

@(test)
library_files_tagged_for_a_program_connect_it_to_what_they_import :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, `
=== game/main.odin
package game
import "../lib"
main :: proc() {}
=== lib/a.odin
#+build-project-name game
package lib
import "../util"
=== util/util.odin
package util
`)
	defer close_workspace(&trial)
	type(&trial, "util/util.odin", "package util\nx := 1\n")
	testing.expect_value(t, check_everything(&trial), "util, game")
	type(&trial, "lib/a.odin", "#+build-project-name game\npackage lib\nimport \"../util\"\ny := 2\n")
	check, has_work := checking.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect(t, has_work)
	covered := checking.covered_directories(&trial.graph, check, context.temp_allocator)
	names := make([dynamic]string, context.temp_allocator)
	for directory in covered {
		append(&names, inside(&trial, directory))
	}
	testing.expect_value(t, strings.join(names[:], " ", context.temp_allocator), "game lib util")
}

@(test)
libraries_are_not_checked_but_their_users_are :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, "\n=== app/app.odin\npackage app\nimport \"core:strings\"\n=== tools/tools.odin\npackage tools\n")
	defer close_workspace(&trial)
	path, _ := os.join_path({trial.view.settings.odin_root, "core/strings/strings.odin"}, context.temp_allocator)
	code, _ := os.read_entire_file(path, context.temp_allocator)
	open_saved(&trial, "app/app.odin")
	open_saved(&trial, "tools/tools.odin")
	check_everything(&trial)
	append(&trial.open, syntax.create(&trial.files, path, 1, string(code)))
	show_workspace(&trial)
	checking.update_file(&trial.graph, trial.view, path, true)
	testing.expect_value(t, check_everything(&trial), "")
	syntax.release(pop(&trial.open))
	append(&trial.open, syntax.create(&trial.files, path, 2, "package strings\n"))
	show_workspace(&trial)
	checking.update_file(&trial.graph, trial.view, path, true)
	testing.expect_value(t, check_everything(&trial), "app")
}

@(test)
one_check_never_names_too_many_packages :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, "\n=== engine/engine.odin\npackage engine\n")
	for i in 0 ..< checking.MAX_PACKAGES_PER_CHECK + 1 {
		fmt.sbprintf(&source, "=== user%d/user.odin\npackage user\nimport \"../engine\"\n", i)
	}
	trial: Trial_Workspace
	open_workspace(&trial, t, strings.to_string(source))
	defer close_workspace(&trial)
	type(&trial, "engine/engine.odin", "package engine\nx := 1\n")
	testing.expect_value(t, strings.count(check_everything(&trial), ","), 2)
}

@(test)
only_packages_connected_to_an_open_file_stay_interesting :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	expect_interesting :: proc(trial: ^Trial_Workspace, expected: string, loc := #caller_location) {
		names := make([dynamic]string)
		for directory in checking.forget_uninteresting(&trial.graph, trial.view) {
			append(&names, inside(trial, directory))
		}
		testing.expect_value(trial.t, strings.join(names[:], " "), expected, loc = loc)
	}
	type(&trial, "game/game.odin", "package game\nimport \"../engine\"\nx := 1\n")
	expect_interesting(&trial, "engine game")
	testing.expect(t, checking.complete_graph(&trial.graph, trial.view))
	expect_interesting(&trial, "app engine game")
	close_file(&trial, "game/game.odin")
	open_saved(&trial, "tools/tools.odin")
	expect_interesting(&trial, "tools")
	testing.expect_value(t, check_everything(&trial), "tools")
	open_saved(&trial, "game/game.odin")
	testing.expect_value(t, check_everything(&trial), "game, app")
}

@(test)
direct_importers_are_checked_before_packages_further_away :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, "\n=== lib/lib.odin\npackage lib\n=== z_direct/z_direct.odin\npackage z_direct\nimport \"../lib\"\n")
	for i in 0 ..< checking.MAX_PACKAGES_PER_CHECK + 1 {
		fmt.sbprintf(&source, "=== a_%d/a.odin\npackage a_%d\nimport \"../z_direct\"\n", i, i)
	}
	trial: Trial_Workspace
	open_workspace(&trial, t, strings.to_string(source))
	defer close_workspace(&trial)
	type(&trial, "lib/lib.odin", "package lib\nx := 1\n")
	checking.complete_graph(&trial.graph, trial.view)

	first, _ := checking.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect_value(t, len(first.packages), 1)
	testing.expect_value(t, inside(&trial, first.packages[0]), "lib")
	checking.finish_check(&trial.graph, first, nil)

	second, _ := checking.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect_value(t, len(second.packages), checking.MAX_PACKAGES_PER_CHECK)
	testing.expect_value(t, inside(&trial, second.packages[0]), "z_direct")
}

@(test)
many_importers_are_split_into_checks_that_can_run_side_by_side :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, "\n=== lib/lib.odin\npackage lib\n")
	for i in 0 ..< checking.MAX_PACKAGES_PER_CHECK + 1 {
		fmt.sbprintf(&source, "=== a_%d/a.odin\npackage a_%d\nimport \"../lib\"\n", i, i)
	}
	trial: Trial_Workspace
	open_workspace(&trial, t, strings.to_string(source))
	defer close_workspace(&trial)
	type(&trial, "lib/lib.odin", "package lib\nx := 1\n")
	checking.complete_graph(&trial.graph, trial.view)

	first := checking.next_checks(&trial.graph, trial.view, {.Several_Packages}, 4)
	if testing.expect_value(t, len(first), 1) {
		testing.expect_value(t, len(first[0].packages), 1)
		checking.finish_check(&trial.graph, first[0], nil)
	}
	rest := checking.next_checks(&trial.graph, trial.view, {.Several_Packages}, 4)
	if testing.expect_value(t, len(rest), 2) {
		testing.expect_value(t, len(rest[0].packages), checking.MAX_PACKAGES_PER_CHECK)
		testing.expect_value(t, len(rest[1].packages), 1)
		testing.expect(t, !slice.contains(rest[0].packages, rest[1].packages[0]))
	}
}
