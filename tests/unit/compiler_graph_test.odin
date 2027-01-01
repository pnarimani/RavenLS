package unit_tests

import "../../src/files"
import "../../src/arenas"
import "../../src/cancellation"
import "../../src/compiler"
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
	trees, settings:           arenas.Pool,
	store:                     files.Store,
	view:                      ^snapshot.View,
	open:                      [dynamic]^syntax.File,
	conflicts:                 []string,
	graph:                     compiler.Graph,
}

@(private = "file")
open_workspace :: proc(trial: ^Trial_Workspace, t: ^testing.T, source: string) {
	context.allocator = context.temp_allocator
	project, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	trial.t = t
	trial.directory = testkit.create_directory(project)
	trial.open = make([dynamic]^syntax.File)
	arenas.init(&trial.trees, syntax.ARENA_LIMITS)
	arenas.init(&trial.settings, workspace.SETTINGS_ARENA_LIMITS)
	files.init_store(&trial.store, &trial.trees)
	compiler.init_graph(&trial.graph)
	show_workspace(trial)
}

@(private = "file")
show_workspace :: proc(trial: ^Trial_Workspace) {
	if trial.view != nil {
		snapshot.release(trial.view)
	}
	settings := workspace.load_settings(&trial.settings, {trial.directory})
	defer workspace.release_settings(settings)
	root := files.create_root(&trial.store)
	defer files.release(root)
	trial.view = snapshot.create({settings = settings, open_files = trial.open[:], root = root}, context.temp_allocator)
}

@(private = "file")
close_workspace :: proc(trial: ^Trial_Workspace) {
	compiler.destroy_graph(&trial.graph)
	snapshot.release(trial.view)
	for file in trial.open {
		syntax.release(file)
	}
	files.destroy_store(&trial.store)
	arenas.destroy(&trial.trees)
	arenas.destroy(&trial.settings)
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
type :: proc(trial: ^Trial_Workspace, path, code: string) -> compiler.Change {
	close_file(trial, path)
	append(&trial.open, syntax.create(&trial.trees, path_of(trial, path), 1, code))
	show_workspace(trial)
	return compiler.update_file(&trial.graph, trial.view, path_of(trial, path), true)
}

@(private = "file")
open_saved :: proc(trial: ^Trial_Workspace, path: string) -> compiler.Change {
	context.allocator = context.temp_allocator
	return type(trial, path, testkit.read_file(trial.directory, path))
}

@(private = "file")
want_packages :: proc(trial: ^Trial_Workspace, names: ..string) {
	for name in names {
		compiler.want_directory(&trial.graph, trial.view, path_of(trial, name))
	}
}

@(private = "file")
check_everything :: proc(trial: ^Trial_Workspace, broken: []string = nil) -> string {
	context.allocator = context.temp_allocator
	checks := make([dynamic]string)
	is_complete := false
	for {
		check, has_work := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
		if !has_work {
			if is_complete {
				break
			}
			is_complete = compiler.complete_graph(&trial.graph, trial.view)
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
		if compiler.separate_programs(&trial.graph, trial.view, check, conflicts[:]) {
			continue
		}
		broken_paths := make([dynamic]string)
		for name in broken {
			append(&broken_paths, name if os.is_absolute_path(name) else path_of(trial, name))
		}
		if compiler.separate_programs(&trial.graph, trial.view, check, broken_paths[:]) {
			continue
		}
		compiler.finish_check(&trial.graph, trial.view, check, broken_paths[:])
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
	testing.expect_value(t, open_saved(&trial, "engine/engine.odin"), compiler.Change.None)
	testing.expect_value(t, check_everything(&trial), "engine")
	open_saved(&trial, "engine/engine.odin")
	testing.expect_value(t, check_everything(&trial), "")
}

@(test)
the_packages_that_import_a_named_one_can_be_wanted_too :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	want_packages(&trial, "engine")
	compiler.want_importing(&trial.graph, trial.view, {path_of(&trial, "engine")}, {path_of(&trial, "app"), path_of(&trial, "game"), path_of(&trial, "tools")})
	testing.expect_value(t, check_everything(&trial), "app engine game")
}

@(test)
an_edit_also_checks_everything_that_imports_the_package :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	testing.expect_value(t, type(&trial, "engine/engine.odin", "package engine\nx := 1\n"), compiler.Change.Changed)
	testing.expect_value(t, check_everything(&trial), "engine, game app")
	testing.expect_value(t, type(&trial, "engine/engine.odin", "package engine\nx := 1\n"), compiler.Change.None)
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
	testing.expect(t, !compiler.complete_graph(&trial.graph, trial.view, &stop))
	testing.expect(t, compiler.find_node(&trial.graph, path_of(&trial, "app")) == nil)
	check, has_work := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect(t, has_work)
	testing.expect_value(t, len(check.packages), 1)
	compiler.finish_check(&trial.graph, trial.view, check, nil)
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
	testing.expect_value(t, compiler.update_file(&trial.graph, trial.view, path_of(&trial, "game/game.odin"), true), compiler.Change.Changed)
	testing.expect_value(t, check_everything(&trial), "app, game")
	testing.expect_value(t, compiler.update_file(&trial.graph, trial.view, path_of(&trial, "game/game.odin"), true), compiler.Change.None)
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
	testing.expect_value(t, compiler.update_file(&trial.graph, trial.view, path_of(&trial, "engine/engine.odin"), true), compiler.Change.Removed)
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

@(test)
an_error_in_a_library_only_holds_back_the_packages_that_import_it :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, "\n=== app/app.odin\npackage app\nimport \"core:fmt\"\n=== game/game.odin\npackage game\n=== tools/tools.odin\npackage tools\n")
	defer close_workspace(&trial)
	want_packages(&trial, "app", "game", "tools")
	strconv := testkit.path_in(trial.view.settings.odin_root, "core/strconv/strconv.odin", context.temp_allocator)
	check, _ := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect_value(t, len(check.packages), 3)
	compiler.finish_check(&trial.graph, trial.view, check, {strconv})
	testing.expect_value(t, check_everything(&trial), "game tools")
}

@(test)
packages_are_checked_alone_after_an_error_that_nothing_explains :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	want_packages(&trial, "app", "engine", "tools")
	testing.expect_value(t, check_everything(&trial, broken = {"/elsewhere/code.odin"}), "app engine tools, app, engine, tools")
}

@(test)
an_error_in_the_runtime_concerns_every_package :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	want_packages(&trial, "app", "engine", "tools")
	core := testkit.path_in(trial.view.settings.odin_root, "base/runtime/core.odin", context.temp_allocator)
	testing.expect_value(t, check_everything(&trial, broken = {core}), "app engine tools")
}

@(test)
programs_next_to_a_broken_one_are_checked_file_by_file :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, SCRIPTS)
	defer close_workspace(&trial)
	trial.graph.checks_closed_programs = true
	want_packages(&trial, "scripts", "game")
	testing.expect_value(t, check_everything(&trial, broken = {"scripts/clean.odin"}), "game scripts, scripts/build.odin, scripts/clean.odin, game")
}

@(test)
a_package_with_a_half_typed_name_stays_one_package :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, "\n=== game/game.odin\npackage game\nmain :: proc() {}\n=== game/new.odin\npackage ga\nx :=\n")
	defer close_workspace(&trial)
	want_packages(&trial, "game")
	testing.expect_value(t, check_everything(&trial, broken = {"game/new.odin"}), "game")
}

@(test)
a_syntax_error_does_not_prove_that_a_folder_is_one_package :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, "\n=== tools/one.odin\npackage main\nmain :: proc() {}\n=== tools/two.odin\npackage main\nx :=\n")
	defer close_workspace(&trial)
	want_packages(&trial, "tools")
	open_saved(&trial, "tools/one.odin")
	testing.expect_value(t, check_everything(&trial, broken = {"tools/two.odin"}), "tools")
	testkit.write_file(trial.directory, "tools/two.odin", "package main\nmain :: proc() {}\n")
	type(&trial, "tools/two.odin", "package main\nmain :: proc() {}\n")
	trial.conflicts = {"tools/two.odin"}
	testing.expect_value(t, check_everything(&trial), "tools, tools/one.odin, tools/two.odin")
}

@(private = "file")
BROKEN_PROGRAMS :: "\n=== tools/one.odin\npackage main\nmain :: proc() {}\n=== tools/two.odin\npackage main\nmain :: proc() {\n\tx := )\n}\n"

@(private = "file")
conclude_with_syntax_error :: proc(trial: ^Trial_Workspace, path: string) -> compiler.Verdict {
	context.allocator = context.temp_allocator
	check, has_work := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect(trial.t, has_work)
	slot: compiler.Process_Slot
	run := compiler.Run{reading = {&trial.graph, trial.view, false, .Utf8}, directory = trial.directory, slot = &slot}
	report := fmt.tprintf(
		`{{
"error_count": 1, "errors": [{{"type": "error", "pos": {{"file": %q, "offset": 37, "line": 4, "column": 7, "end_column": 8}}, "msgs": ["Syntax Error: Expected an operand"]}}]}}`,
		path_of(trial, path),
	)
	performed := compiler.conclude(run, compiler.prepare(run, check), {output = report, exit_code = 1})
	defer compiler.release_problems(performed.collected)
	if performed.verdict == .Checked {
		testing.expect_value(trial.t, len(performed.files), 1)
	}
	return performed.verdict
}

@(test)
the_files_that_changed_during_a_check_are_named_after_they_are_forgotten :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, BROKEN_PROGRAMS)
	defer close_workspace(&trial)
	want_packages(&trial, "tools")
	context.allocator = context.temp_allocator
	check, has_work := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect(t, has_work)
	slot: compiler.Process_Slot
	run := compiler.Run{reading = {&trial.graph, trial.view, false, .Utf8}, directory = trial.directory, slot = &slot}
	prepared := compiler.prepare(run, check)
	testkit.write_file(trial.directory, "tools/two.odin", "package main\nmain :: proc() {}\n")
	path := path_of(&trial, "tools/two.odin")
	report := fmt.tprintf("{{\n\"error_count\": 1, \"errors\": [{{\"type\": \"error\", \"pos\": {{\"file\": %q, \"offset\": 0, \"line\": 1, \"column\": 1, \"end_column\": 2}}, \"msgs\": [\"Undeclared name: x\"]}}]}}", path)
	performed := compiler.conclude(run, prepared, {output = report, exit_code = 1})
	testing.expect_value(t, performed.verdict, compiler.Verdict.Outdated)
	testing.expect_value(t, len(performed.outdated), 1)
	if len(performed.outdated) == 1 {
		testing.expect_value(t, performed.outdated[0], path)
	}
}

@(test)
a_syntax_error_in_a_closed_program_is_reported :: proc(t: ^testing.T) {
	for opened in ([]string{"", "tools/one.odin"}) {
		trial: Trial_Workspace
		open_workspace(&trial, t, BROKEN_PROGRAMS)
		defer close_workspace(&trial)
		want_packages(&trial, "tools")
		if opened != "" {
			open_saved(&trial, opened)
		}
		testing.expect_value(t, conclude_with_syntax_error(&trial, "tools/two.odin"), compiler.Verdict.Checked)
	}
}

@(test)
a_broken_program_that_will_be_checked_alone_separates_its_folder :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, BROKEN_PROGRAMS)
	defer close_workspace(&trial)
	want_packages(&trial, "tools")
	open_saved(&trial, "tools/two.odin")
	testing.expect_value(t, conclude_with_syntax_error(&trial, "tools/two.odin"), compiler.Verdict.Separated)
}

@(test)
a_mistyped_package_name_does_not_split_a_folder_with_one_program :: proc(t: ^testing.T) {
	for source in ([]string {
		"\n=== game/main.odin\npackage gaem\nmain :: proc() {}\n=== game/help.odin\npackage game\n",
		"\n=== game/main.odin\npackage game\nmain :: proc() {}\n=== game/help.odin\npackage gaem\n=== game/player.odin\npackage game\n",
	}) {
		trial: Trial_Workspace
		open_workspace(&trial, t, source)
		defer close_workspace(&trial)
		trial.graph.checks_closed_programs = true
		trial.conflicts = {"game/help.odin"}
		want_packages(&trial, "game")
		testing.expect_value(t, check_everything(&trial), "game")
	}
}

@(test)
a_fixed_library_no_longer_holds_back_its_importers :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, "\n=== app/app.odin\npackage app\nimport \"core:fmt\"\n=== game/game.odin\npackage game\n")
	defer close_workspace(&trial)
	want_packages(&trial, "app", "game")
	strconv := testkit.path_in(trial.view.settings.odin_root, "core/strconv/strconv.odin", context.temp_allocator)
	check, _ := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	compiler.finish_check(&trial.graph, trial.view, check, {strconv})
	testing.expect_value(t, check_everything(&trial), "game")
	want_packages(&trial, "app", "game")
	testing.expect_value(t, check_everything(&trial), "game, app")
	want_packages(&trial, "app", "game")
	testing.expect_value(t, check_everything(&trial), "app game")
}

@(test)
a_broken_file_for_no_target_only_holds_back_its_importers :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, "\n=== bad/bad.odin\n#+build linux nonsense\npackage bad\n=== one/one.odin\npackage one\nimport \"../bad\"\n=== two/two.odin\npackage two\nimport \"../bad\"\n=== tools/tools.odin\npackage tools\n")
	defer close_workspace(&trial)
	want_packages(&trial, "one", "two", "tools")
	check, _ := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect_value(t, len(check.packages), 3)
	compiler.finish_check(&trial.graph, trial.view, check, {path_of(&trial, "bad/bad.odin")})
	testing.expect_value(t, check_everything(&trial), "tools")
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
main :: proc() {}
=== mixed/two.odin
package two
main :: proc() {}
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
closed_programs_in_one_folder_are_checked_file_by_file_on_request :: proc(t: ^testing.T) {
	trial: Trial_Workspace
	open_workspace(&trial, t, SCRIPTS)
	defer close_workspace(&trial)
	trial.conflicts = {"scripts/clean.odin", "mixed/one.odin"}
	trial.graph.checks_closed_programs = true
	for name in ([]string{"scripts", "mixed", "game"}) {
		compiler.want_directory(&trial.graph, trial.view, path_of(&trial, name))
	}
	testing.expect_value(t, check_everything(&trial), "game mixed scripts, mixed/one.odin, mixed/two.odin, scripts/build.odin, scripts/clean.odin, game")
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
=== ravenls.json5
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
	check, has_work := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect(t, has_work)
	covered := compiler.covered_directories(&trial.graph, check, context.temp_allocator)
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
	append(&trial.open, syntax.create(&trial.trees, path, 1, string(code)))
	show_workspace(&trial)
	compiler.update_file(&trial.graph, trial.view, path, true)
	testing.expect_value(t, check_everything(&trial), "")
	syntax.release(pop(&trial.open))
	append(&trial.open, syntax.create(&trial.trees, path, 2, "package strings\n"))
	show_workspace(&trial)
	compiler.update_file(&trial.graph, trial.view, path, true)
	testing.expect_value(t, check_everything(&trial), "app")
}

@(test)
only_packages_connected_to_an_open_file_stay_interesting :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial_Workspace
	open_workspace(&trial, t, LAYERS)
	defer close_workspace(&trial)
	expect_interesting :: proc(trial: ^Trial_Workspace, expected: string, loc := #caller_location) {
		names := make([dynamic]string)
		for directory in compiler.forget_uninteresting(&trial.graph, trial.view) {
			append(&names, inside(trial, directory))
		}
		testing.expect_value(trial.t, strings.join(names[:], " "), expected, loc = loc)
	}
	type(&trial, "game/game.odin", "package game\nimport \"../engine\"\nx := 1\n")
	expect_interesting(&trial, "engine game")
	testing.expect(t, compiler.complete_graph(&trial.graph, trial.view))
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
	for i in 0 ..< compiler.MAX_PACKAGES_PER_CHECK + 1 {
		fmt.sbprintf(&source, "=== a_%d/a.odin\npackage a_%d\nimport \"../z_direct\"\n", i, i)
	}
	trial: Trial_Workspace
	open_workspace(&trial, t, strings.to_string(source))
	defer close_workspace(&trial)
	type(&trial, "lib/lib.odin", "package lib\nx := 1\n")
	compiler.complete_graph(&trial.graph, trial.view)

	first, _ := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect_value(t, len(first.packages), 1)
	testing.expect_value(t, inside(&trial, first.packages[0]), "lib")
	compiler.finish_check(&trial.graph, trial.view, first, nil)

	second, _ := compiler.next_check(&trial.graph, trial.view, {.Several_Packages})
	testing.expect_value(t, len(second.packages), compiler.MAX_PACKAGES_PER_CHECK)
	testing.expect_value(t, inside(&trial, second.packages[0]), "z_direct")
}

@(test)
many_importers_are_split_into_checks_that_can_run_side_by_side :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, "\n=== lib/lib.odin\npackage lib\n")
	for i in 0 ..< compiler.MAX_PACKAGES_PER_CHECK + 1 {
		fmt.sbprintf(&source, "=== a_%d/a.odin\npackage a_%d\nimport \"../lib\"\n", i, i)
	}
	trial: Trial_Workspace
	open_workspace(&trial, t, strings.to_string(source))
	defer close_workspace(&trial)
	type(&trial, "lib/lib.odin", "package lib\nx := 1\n")
	compiler.complete_graph(&trial.graph, trial.view)

	first := compiler.next_checks(&trial.graph, trial.view, {.Several_Packages}, 4)
	if testing.expect_value(t, len(first), 1) {
		testing.expect_value(t, len(first[0].packages), 1)
		compiler.finish_check(&trial.graph, trial.view, first[0], nil)
	}
	rest := compiler.next_checks(&trial.graph, trial.view, {.Several_Packages}, 4)
	if testing.expect_value(t, len(rest), 2) {
		testing.expect_value(t, len(rest[0].packages), compiler.MAX_PACKAGES_PER_CHECK)
		testing.expect_value(t, len(rest[1].packages), 1)
		testing.expect(t, !slice.contains(rest[0].packages, rest[1].packages[0]))
	}
}

@(test)
an_excluded_folder_is_not_searched_for_importers :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial_Workspace
	open_workspace(&trial, t, "\n=== ravenls.json5\n{\"exclude\": [\"vendor\"]}\n=== lib/lib.odin\npackage lib\n=== app/app.odin\npackage app\nimport \"../lib\"\n=== vendor/user/user.odin\npackage user\nimport \"../../lib\"\n")
	defer close_workspace(&trial)
	type(&trial, "lib/lib.odin", "package lib\nx := 1\n")
	testing.expect(t, compiler.complete_graph(&trial.graph, trial.view))
	testing.expect_value(t, check_everything(&trial), "lib, app")
}

