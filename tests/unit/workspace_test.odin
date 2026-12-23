package unit_tests

import "../../src/arenas"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
Project :: struct {
	t:         ^testing.T,
	directory: string,
	pool:      arenas.Pool,
	settings:  ^workspace.Settings,
}

@(private = "file")
open_project :: proc(t: ^testing.T, project: ^Project, source: string) {
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	project.t = t
	project.directory = testkit.create_directory(files)
	arenas.init(&project.pool, workspace.SETTINGS_ARENA_LIMITS)
	project.settings = workspace.load_settings(&project.pool, {project.directory})
}

@(private = "file")
close_project :: proc(project: ^Project) {
	workspace.release_settings(project.settings)
	testing.expect_value(project.t, arenas.live_count(&project.pool), 0)
	arenas.destroy(&project.pool)
	testkit.remove_directory(project.directory)
}

@(private = "file")
join :: proc(parts: ..string) -> string {
	path, _ := os.join_path(parts, context.temp_allocator)
	return path
}

@(test)
a_project_without_configuration_uses_the_installed_collections :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, "package game\n")
	defer close_project(&project)

	settings := project.settings
	testing.expect_value(t, len(settings.problems), 0)
	testing.expect_value(t, settings.target.os, ODIN_OS)
	testing.expect_value(t, settings.target.arch, ODIN_ARCH)
	testing.expect(t, os.is_directory(join(settings.odin_root, "core", "fmt")))
	for name in ([]string{"base", "core", "vendor", "shared"}) {
		directory, known := workspace.resolve_import(settings, "/anywhere", strings.concatenate({name, ":some/package"}))
		testing.expect(t, known)
		testing.expect_value(t, directory, join(settings.odin_root, name, "some", "package"))
	}
}

@(test)
configuration_describes_how_the_project_is_built :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, `
=== odinls.json
{
	// comments are welcome
	"collections": {"engine": "libs/engine", "shared": "/opt/odin/shared"},
	"target": "windows_amd64",
	"defines": {"LEVELS": 3, "DEMO": true, "TITLE": "my game"},
	"check_flags": ["-vet", "-strict-style"],
}
=== main.odin
package main
`)
	defer close_project(&project)

	settings := project.settings
	testing.expect_value(t, len(settings.problems), 0)
	testing.expect_value(t, settings.target, workspace.Target{"windows_amd64", .Windows, .amd64})
	testing.expect(t, slice.equal(settings.check_flags, []string{"-vet", "-strict-style"}))
	testing.expect(t, slice.equal(settings.defines, []workspace.Define{{"DEMO", "true"}, {"LEVELS", "3"}, {"TITLE", "my game"}}))

	engine, engine_known := workspace.resolve_import(settings, "/anywhere", "engine:render")
	testing.expect(t, engine_known)
	testing.expect_value(t, engine, join(project.directory, "libs", "engine", "render"))
	shared, _ := workspace.resolve_import(settings, "/anywhere", "shared:tools")
	testing.expect_value(t, shared, join("/opt/odin/shared", "tools"))
}

@(test)
imports_without_a_collection_are_relative_to_their_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, "package game\n")
	defer close_project(&project)

	directory, known := workspace.resolve_import(project.settings, join("/games", "chess", "src"), "../engine")
	testing.expect(t, known)
	testing.expect_value(t, directory, join("/games", "chess", "engine"))
	_, unknown := workspace.resolve_import(project.settings, "/games", "missing:thing")
	testing.expect(t, !unknown)
}

@(test)
mistakes_in_the_configuration_are_explained :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {config, problem: string}{
		{`{"collections": `, "odinls.json is not valid JSON"},
		{`{"collections": 3}`, `setting "collections" has the wrong type`},
		{`{"target": "amiga_68k"}`, `unknown target "amiga_68k"`},
		{`{"odin_root": "/no/such/odin"}`, `"/no/such/odin" is not an Odin installation`},
		{`{"defines": {"A": [1]}}`, `define "A" must be a number, a boolean or a string`},
		{`{"colections": {}}`, `unknown setting "colections"`},
	}
	for c in cases {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== odinls.json\n", c.config, "\n"}))
		defer close_project(&project)
		found := len(project.settings.problems) == 1 && strings.contains(project.settings.problems[0], c.problem)
		testing.expectf(t, found, "%s: expected a problem about %q, got %q", c.config, c.problem, project.settings.problems)
	}
}

@(test)
the_configured_root_wins_over_the_environment :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== core/fmt/fmt.odin\npackage fmt\n=== base/runtime/core.odin\npackage runtime\n")
	custom := testkit.create_directory(files)
	defer testkit.remove_directory(custom)

	configured, _ := workspace.find_odin_root(custom, ODIN_ROOT)
	testing.expect_value(t, configured, custom)
	from_environment, _ := workspace.find_odin_root("", custom)
	testing.expect_value(t, from_environment, custom)
}

@(test)
only_files_for_the_target_belong_to_a_package :: proc(t: ^testing.T) {
	windows := workspace.Target{"windows_amd64", .Windows, .amd64}
	included := []string{
		"player.odin",
		"player_windows.odin",
		"player_amd64.odin",
		"player_windows_amd64.odin",
		"player_Windows.odin",
		"player_test.odin",
		"player_posix.odin",
		"player_linux_test.odin",
		"linux.odin",
	}
	excluded := []string{
		"player_linux.odin",
		"player_arm64.odin",
		"player_windows_arm64.odin",
		"player_linux_amd64.odin",
		"_player.odin",
		".player.odin",
		"player.txt",
		"player.odin.bak",
	}
	for name in included {
		testing.expectf(t, workspace.is_package_file(name, windows), "%s should be included", name)
	}
	for name in excluded {
		testing.expectf(t, !workspace.is_package_file(name, windows), "%s should be left out", name)
	}
}

@(test)
packages_are_listed_with_their_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(`
=== main.odin
package main
=== game/player.odin
package game
=== game/enemy.odin
package game
=== game/notes.txt
hello
=== assets/readme.txt
hello
=== .git/hidden.odin
package hidden
`)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)

	packages := workspace.list_packages(directory)
	testing.expect(t, slice.equal(packages, []workspace.Package{{"", directory}, {"game", join(directory, "game")}}))
	game_files := workspace.list_package_files(join(directory, "game"), workspace.host_target())
	testing.expect(t, slice.equal(game_files, []string{join(directory, "game", "enemy.odin"), join(directory, "game", "player.odin")}))
}

@(test)
files_on_disk_are_loaded_once_until_they_change :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	path := join(directory, "main.odin")

	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	sources: workspace.Sources
	workspace.init_sources(&sources, &pool)

	first := workspace.load_source(&sources, path)
	second := workspace.load_source(&sources, path)
	testing.expect_value(t, first, second)
	testing.expect_value(t, first.text, "package game\n")

	_ = os.write_entire_file(path, "package changed\n")
	workspace.forget_source(&sources, path)
	third := workspace.load_source(&sources, path)
	testing.expect_value(t, third.text, "package changed\n")
	testing.expect_value(t, first.text, "package game\n")
	testing.expect(t, workspace.load_source(&sources, join(directory, "missing.odin")) == nil)

	syntax.release(first)
	syntax.release(second)
	syntax.release(third)
	workspace.destroy_sources(&sources)
	testing.expect_value(t, arenas.live_count(&pool), 0)
}

@(test)
rarely_used_files_make_room_for_new_ones :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== a.odin\npackage aaaa\n=== b.odin\npackage bbbb\n=== c.odin\npackage cccc\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)

	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	sources: workspace.Sources
	workspace.init_sources(&sources, &pool)
	defer workspace.destroy_sources(&sources)

	visit :: proc(sources: ^workspace.Sources, path: string) {
		file := workspace.load_source(sources, path)
		_ = syntax.tree(file)
		workspace.return_source(sources, file)
	}
	visit(&sources, join(directory, "a.odin"))
	one_tree := workspace.loaded_memory(&sources)
	testing.expect(t, one_tree > 10 * len("package aaaa\n"), "the budget does not count the tree")
	sources.budget = 2 * one_tree
	for name in ([]string{"b.odin", "a.odin", "c.odin"}) {
		visit(&sources, join(directory, name))
	}
	testing.expect_value(t, arenas.live_count(&pool), 2)
	testing.expect(t, workspace.is_source_loaded(&sources, join(directory, "a.odin")))
	testing.expect(t, !workspace.is_source_loaded(&sources, join(directory, "b.odin")))
	testing.expect(t, workspace.is_source_loaded(&sources, join(directory, "c.odin")))
}
