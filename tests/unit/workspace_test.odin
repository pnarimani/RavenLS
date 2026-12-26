package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/index"
import "../../src/machine"
import "../../src/services/checking"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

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
=== ravenls.json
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
	testing.expect_value(t, settings.target, workspace.Target{"windows_amd64", .Windows, .amd64, .Default})
	testing.expect(t, slice.equal(settings.check_flags, []string{"-vet", "-strict-style"}))
	testing.expect(t, slice.equal(settings.defines, []workspace.Define{{"DEMO", "true"}, {"LEVELS", "3"}, {"TITLE", "my game"}}))

	engine, engine_known := workspace.resolve_import(settings, "/anywhere", "engine:render")
	testing.expect(t, engine_known)
	testing.expect_value(t, engine, join(project.directory, "libs", "engine", "render"))
	shared, _ := workspace.resolve_import(settings, "/anywhere", "shared:tools")
	testing.expect_value(t, shared, at(join("/opt/odin/shared", "tools")))
}

@(test)
imports_without_a_collection_are_relative_to_their_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, "package game\n")
	defer close_project(&project)

	directory, known := workspace.resolve_import(project.settings, join("/games", "chess", "src"), "../engine")
	testing.expect(t, known)
	testing.expect_value(t, directory, at(join("/games", "chess", "engine")))
	_, unknown := workspace.resolve_import(project.settings, "/games", "missing:thing")
	testing.expect(t, !unknown)
}

@(test)
inlay_hint_places_left_out_or_null_keep_their_default :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	usual := workspace.Inlay_Hints{.Parameter_Names, .Literal_Parameter_Names}
	cases := []struct {
		config: string,
		places: workspace.Inlay_Hints,
	} {
		{`{}`, usual},
		{`{"inlay_hints": {}}`, usual},
		{`{"inlay_hints": null}`, usual},
		{`{"inlay_hints": {"parameter_names": null, "loop_types": null}}`, usual},
		{`{"inlay_hints": {"loop_types": true}}`, usual + {.Loop_Types}},
		{`{"inlay_hints": {"parameter_names": false}}`, {.Literal_Parameter_Names}},
	}
	for c in cases {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json\n", c.config, "\n"}))
		defer close_project(&project)
		testing.expectf(t, project.settings.hints == c.places, "%s: expected %v, got %v", c.config, c.places, project.settings.hints)
		testing.expectf(t, len(project.settings.problems) == 0, "%s: %q", c.config, project.settings.problems)
	}
}

@(test)
mistakes_in_the_configuration_are_explained :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {config, problem: string}{
		{`{"collections": `, "ravenls.json is not valid JSON"},
		{`{"collections": 3}`, `setting "collections" has the wrong type`},
		{`{"target": "amiga_68k"}`, `unknown target "amiga_68k"`},
		{`{"odin_root": "/no/such/odin"}`, `"/no/such/odin" is not an Odin installation`},
		{`{"defines": {"A": [1]}}`, `define "A" must be a number, a boolean or a string`},
		{`{"colections": {}}`, `unknown setting "colections"`},
		{`{"format": {"indentation": "dots"}}`, `format setting "indentation" must be one of ["tabs", "spaces"]`},
		{`{"format": {"tab_width": 99}}`, `format setting "tab_width" must be between 1 and 16`},
		{`{"format": {"line_width": 5}}`, `format setting "line_width" must be between 20 and 1000`},
		{`{"format": {"tab_width": "4"}}`, `format setting "tab_width" must be between 1 and 16`},
		{`{"format": {"alignment": ""}}`, `format setting "alignment" must be one of ["keep", "always", "never"]`},
		{`{"check_delay": -1}`, `setting "check_delay" must be between 0 and 5000`},
		{`{"check_delay": 5001}`, `setting "check_delay" must be between 0 and 5000`},
		{`{"check_delay": 0.5}`, `setting "check_delay" must be between 0 and 5000`},
		{`{"check_delay": "50"}`, `setting "check_delay" must be between 0 and 5000`},
		{`{"check_delay": {"battery": 5001}}`, `setting "check_delay.battery" must be between 0 and 5000`},
		{`{"check_delay": {"plugged_in": "fast"}}`, `setting "check_delay.plugged_in" must be between 0 and 5000`},
		{`{"check_delay": {"mains": 5}}`, `unknown setting "check_delay.mains"`},
		{`{"inlay_hint_types": true}`, `unknown setting "inlay_hint_types"`},
		{`{"inlay_hints": {"loops": true}}`, `unknown setting "loops"`},
		{`{"inlay_hints": {"loop_types": 1}}`, `has the wrong type`},
	}
	for c in cases {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json\n", c.config, "\n"}))
		defer close_project(&project)
		found := len(project.settings.problems) == 1 && strings.contains(testkit.slashed(project.settings.problems[0]), testkit.slashed(c.problem))
		testing.expectf(t, found, "%s: expected a problem about %q, got %q", c.config, c.problem, project.settings.problems)
	}
}

@(test)
the_pause_before_a_check_follows_the_power_unless_it_is_configured :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Case :: struct {
		config:   string,
		power:    machine.Power,
		expected: int,
	}
	for c in ([]Case {
			{`{}`, .Unknown, 150},
			{`{}`, .Battery, 150},
			{`{}`, .Plugged_In, 50},
			{`{"check_delay": null}`, .Plugged_In, 50},
			{`{"check_delay": 0}`, .Battery, 0},
			{`{"check_delay": 700}`, .Plugged_In, 700},
			{`{"check_delay": 700}`, .Battery, 700},
			{`{"check_delay": 9000}`, .Plugged_In, 50},
			{`{"check_delay": {"plugged_in": 30, "battery": 300}}`, .Plugged_In, 30},
			{`{"check_delay": {"plugged_in": 30, "battery": 300}}`, .Battery, 300},
			{`{"check_delay": {"plugged_in": 30, "battery": 300}}`, .Unknown, 300},
			{`{"check_delay": {"plugged_in": 0}}`, .Plugged_In, 0},
			{`{"check_delay": {"plugged_in": 30}}`, .Battery, 150},
			{`{"check_delay": {"battery": 300}}`, .Plugged_In, 50},
			{`{"check_delay": {"battery": null}}`, .Battery, 150},
			{`{"check_delay": {}}`, .Plugged_In, 50},
			{`{"check_delay": {"plugged_in": 30, "battery": 9000}}`, .Plugged_In, 30},
			{`{"check_delay": {"plugged_in": 30, "battery": 9000}}`, .Battery, 150},
		}) {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json\n", c.config, "\n"}))
		defer close_project(&project)
		pause := checking.typing_pause(project.settings, c.power)
		testing.expectf(t, pause == time.Duration(c.expected) * time.Millisecond, "%s with %v: %v", c.config, c.power, pause)
	}
}

@(test)
format_settings_that_are_null_count_as_unset :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, "\n=== ravenls.json\n{\"format\": {\"line_width\": null, \"braces\": null, \"tab_width\": 2.0}}\n")
	defer close_project(&project)
	testing.expectf(t, len(project.settings.problems) == 0, "%q", project.settings.problems)
	testing.expect_value(t, project.settings.style.tab_width, 2)
}

@(test)
the_configured_root_wins_over_the_environment :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== core/fmt/fmt.odin\npackage fmt\n=== base/runtime/core.odin\npackage runtime\n")
	custom := testkit.create_directory(files)
	defer testkit.remove_directory(custom)

	configured, _ := workspace.find_odin_root(custom, ODIN_ROOT)
	testing.expect_value(t, configured.canonical, custom)
	from_environment, _ := workspace.find_odin_root("", custom)
	testing.expect_value(t, from_environment.canonical, custom)
}

@(test)
the_subtarget_of_the_check_flags_decides_which_files_are_built :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, `
=== ravenls.json
{"target": "darwin_arm64", "check_flags": ["-subtarget:iphone"]}
=== main.odin
package main
`)
	defer close_project(&project)

	testing.expect_value(t, project.settings.target.subtarget, runtime.Odin_Platform_Subtarget_Type.iPhone)
}

@(test)
only_files_for_the_target_belong_to_a_package :: proc(t: ^testing.T) {
	windows := workspace.Target{"windows_amd64", .Windows, .amd64, .Default}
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

@(private = "file")
Disk :: struct {
	directory: string,
	pool:      arenas.Pool,
	sources:   workspace.Sources,
}

@(private = "file")
open_disk :: proc(t: ^testing.T, disk: ^Disk, source: string) {
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	disk.directory = testkit.create_directory(files)
	arenas.init(&disk.pool, syntax.ARENA_LIMITS, runtime.heap_allocator())
	workspace.init_sources(&disk.sources, &disk.pool, allocator = runtime.heap_allocator())
}

@(private = "file")
close_disk :: proc(t: ^testing.T, disk: ^Disk) {
	workspace.destroy_sources(&disk.sources)
	testing.expect_value(t, arenas.live_count(&disk.pool), 0)
	arenas.destroy(&disk.pool)
	testkit.remove_directory(disk.directory)
}

@(private = "file")
expect_source :: proc(t: ^testing.T, disk: ^Disk, name, expected: string, loc := #caller_location) {
	file := workspace.load_source(&disk.sources, join(disk.directory, name))
	if testing.expect(t, file != nil, loc = loc) {
		testing.expect_value(t, file.text, expected, loc = loc)
		workspace.return_source(&disk.sources, file)
	}
}

@(test)
files_still_in_use_are_not_read_a_second_time :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	disk: Disk
	open_disk(t, &disk, "\n=== used.odin\npackage game\n=== other.odin\npackage game\n")
	defer close_disk(t, &disk)
	disk.sources.budget = 1
	used := workspace.load_source(&disk.sources, join(disk.directory, "used.odin"))
	expect_source(t, &disk, "other.odin", "package game\n")
	again := workspace.load_source(&disk.sources, join(disk.directory, "used.odin"))
	testing.expect(t, used == again, "forgetting a file in use only creates a second copy")
	workspace.return_source(&disk.sources, again)
	workspace.return_source(&disk.sources, used)
	expect_source(t, &disk, "other.odin", "package game\n")
	testing.expect(t, !workspace.is_source_loaded(&disk.sources, join(disk.directory, "used.odin")))
}

@(test)
the_cache_does_not_search_for_room_while_everything_is_in_use :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	FILE_COUNT :: 400
	disk: Disk
	open_disk(t, &disk, "package game\n")
	defer close_disk(t, &disk)
	for i in 0 ..< FILE_COUNT {
		testkit.write_file(disk.directory, fmt.tprintf("file_%d.odin", i), "package game\n")
	}
	disk.sources.budget = 256 << 10
	users: [FILE_COUNT]^syntax.File
	for &file, i in users {
		file = workspace.load_source(&disk.sources, join(disk.directory, fmt.tprintf("file_%d.odin", i)))
		workspace.return_source(&disk.sources, syntax.retain(file))
	}
	testing.expect(t, workspace.loaded_memory(&disk.sources) > 10 * disk.sources.budget)
	testing.expectf(t, disk.sources.searches < FILE_COUNT, "searched %d times", disk.sources.searches)

	for file in users {
		workspace.return_source(&disk.sources, file)
	}
	testing.expect(t, workspace.loaded_memory(&disk.sources) <= 2 * disk.sources.budget)
}

@(test)
a_lower_budget_gives_files_back_without_a_request :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	FILE_COUNT :: 60
	disk: Disk
	open_disk(t, &disk, "package game\n")
	defer close_disk(t, &disk)
	path_of :: proc(disk: ^Disk, i: int) -> string {
		return join(disk.directory, fmt.tprintf("file_%d.odin", i))
	}
	used: ^syntax.File
	for i in 0 ..< FILE_COUNT {
		testkit.write_file(disk.directory, fmt.tprintf("file_%d.odin", i), "package game\n")
		file := workspace.load_source(&disk.sources, path_of(&disk, i))
		if i == 0 {
			used = file
		} else {
			workspace.return_source(&disk.sources, file)
		}
	}
	one_file := workspace.loaded_memory(&disk.sources) / FILE_COUNT
	workspace.limit_sources(&disk.sources, 3 * one_file)
	newest := workspace.load_source(&disk.sources, path_of(&disk, FILE_COUNT - 1))
	workspace.return_source(&disk.sources, newest)
	testing.expect(t, workspace.loaded_memory(&disk.sources) > 40 * one_file, "one file waited until all others were released")
	workspace.trim_sources(&disk.sources)
	testing.expect_value(t, workspace.loaded_memory(&disk.sources), 3 * one_file)
	testing.expect(t, workspace.is_source_loaded(&disk.sources, path_of(&disk, 0)), "a file in use was forgotten")
	testing.expect(t, workspace.is_source_loaded(&disk.sources, path_of(&disk, FILE_COUNT - 1)), "the newest file was forgotten")

	workspace.limit_sources(&disk.sources, 0)
	workspace.trim_sources(&disk.sources)
	testing.expect_value(t, workspace.loaded_memory(&disk.sources), one_file)
	workspace.return_source(&disk.sources, used)
	workspace.trim_sources(&disk.sources)
	testing.expect_value(t, workspace.loaded_memory(&disk.sources), 0)
}

@(test)
a_file_changed_behind_our_back_is_read_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	disk: Disk
	open_disk(t, &disk, "package old\n")
	defer close_disk(t, &disk)
	expect_source(t, &disk, "main.odin", "package old\n")
	testkit.write_file(disk.directory, "main.odin", "package newer\n")
	expect_source(t, &disk, "main.odin", "package newer\n")
	testkit.write_file(disk.directory, "main.odin", "package newly\n")
	expect_source(t, &disk, "main.odin", "package newly\n")

	_ = os.remove(join(disk.directory, "main.odin"))
	testing.expect(t, workspace.load_source(&disk.sources, join(disk.directory, "main.odin")) == nil)
	testing.expect(t, !workspace.is_source_loaded(&disk.sources, join(disk.directory, "main.odin")))
}

@(test)
a_reported_change_is_read_even_if_size_and_time_are_the_same :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	disk: Disk
	open_disk(t, &disk, "package old\n")
	defer close_disk(t, &disk)
	path := join(disk.directory, "main.odin")
	long_ago := time.unix(1_000_000_000, 0)
	_ = os.change_times(path, long_ago, long_ago)
	expect_source(t, &disk, "main.odin", "package old\n")

	testkit.write_file(disk.directory, "main.odin", "package new\n")
	_ = os.change_times(path, long_ago, long_ago)
	workspace.forget_source(&disk.sources, path)
	expect_source(t, &disk, "main.odin", "package new\n")
}

@(test)
a_change_during_a_load_is_noticed_by_the_next_load :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Race :: struct {
		disk:     Disk,
		path:     string,
		finished: bool,
	}
	race: Race
	open_disk(t, &race.disk, "package game\n")
	defer close_disk(t, &race.disk)
	race.path = join(race.disk.directory, "main.odin")

	for round in 0 ..< 200 {
		sync.atomic_store(&race.finished, false)
		loader := thread.create_and_start_with_poly_data(&race, proc(race: ^Race) {
			for !sync.atomic_load(&race.finished) {
				if file := workspace.load_source(&race.disk.sources, race.path); file != nil {
					workspace.return_source(&race.disk.sources, file)
				}
			}
			free_all(context.temp_allocator)
		})
		final := strings.concatenate({"package game", strings.repeat("x", round % 17), "\n"})
		_ = os.write_entire_file(race.path, "package other\n")
		_ = os.write_entire_file(race.path, final)
		sync.atomic_store(&race.finished, true)
		thread.join(loader)
		thread.destroy(loader)
		expect_source(t, &race.disk, "main.odin", final)
	}
}

@(test)
linked_directories_are_followed_without_going_in_circles :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project, _ := testkit.parse_project("\n=== main.odin\npackage main\n=== game/player.odin\npackage game\n")
	directory := testkit.create_directory(project)
	defer testkit.remove_directory(directory)
	library, _ := testkit.parse_project("\n=== render.odin\npackage render\n")
	elsewhere := testkit.create_directory(library)
	defer testkit.remove_directory(elsewhere)
	testing.expect(t, testkit.create_link(elsewhere, join(directory, "render")) == nil)
	testing.expect(t, testkit.create_link(directory, join(directory, "game", "loop")) == nil)
	testing.expect(t, testkit.create_link(join(elsewhere, "render.odin"), join(directory, "game", "shared.odin")) == nil)

	expected := []workspace.Package{{"", directory}, {"game", join(directory, "game")}, {"render", elsewhere}}
	packages := workspace.list_packages(directory)
	testing.expectf(t, slice.equal(packages, expected), "got %v", packages)

	files := workspace.list_package_files(join(directory, "game"), workspace.host_target())
	expected_files := []string{join(directory, "game", "player.odin"), join(elsewhere, "render.odin")}
	slice.sort(expected_files)
	testing.expectf(t, slice.equal(files, expected_files), "got %q", files)
	linked := workspace.list_package_files(join(directory, "render"), workspace.host_target())
	testing.expect(t, slice.equal(linked, []string{join(elsewhere, "render.odin")}))
	testing.expect_value(t, workspace.canonical_path(join(directory, "render", "unsaved.odin")), join(elsewhere, "unsaved.odin"))
}

@(test)
a_walk_continues_where_it_was_interrupted :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, `
=== ravenls.json
{"exclude": ["build", "vendored/old"]}
=== app/app.odin
package app
=== app/build/made.odin
package made
=== app/deep/down/down.odin
package down
=== .cache/hidden.odin
package hidden
=== vendored/new/new.odin
package new
=== vendored/old/old.odin
package old
=== zoo/zoo.odin
package zoo
`)
	defer close_project(&project)
	testing.expect_value(t, len(project.settings.problems), 0)
	walk: workspace.Package_Walk
	workspace.begin_walk(&walk, project.settings)
	defer workspace.end_walk(&walk)
	stop: cancellation.Token
	names := make([dynamic]string)
	for _ in 0 ..< 100 {
		stop = {}
		directory, progress := workspace.next_package(&walk, &stop)
		if progress == .Finished {
			break
		}
		if progress == .Found {
			append(&names, testkit.slashed(strings.trim_prefix(directory, project.directory), context.temp_allocator))
			testkit.write_file(project.directory, "app/late/late.odin", "package late\n")
		}
		cancellation.cancel(&stop)
		_, interrupted := workspace.next_package(&walk, &stop)
		testing.expect(t, interrupted != .Found)
	}
	testing.expect_value(t, strings.join(names[:], " "), "/app /app/deep/down /vendored/new /zoo")
}

@(test)
listing_packages_can_be_stopped :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	stop: cancellation.Token
	cancellation.cancel(&stop)
	testing.expect_value(t, len(workspace.list_packages(ODIN_ROOT, &stop)), 0)
}

@(private = "file")
Crowd :: struct {
	reader:         workspace.Bulk_Reader,
	path:           string,
	inside, peak:   int,
	visits:         int,
}

@(test)
large_files_wait_for_room_when_everything_is_read :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n\nlives := 3\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	crowd: Crowd
	crowd.path = join(directory, "main.odin")
	code_size := len("package game\n\nlives := 3\n")
	workspace.init_bulk_reader(&crowd.reader, 2 * code_size * workspace.TREE_BYTES_PER_CODE_BYTE, runtime.heap_allocator())
	defer workspace.destroy_bulk_reader(&crowd.reader)

	threads: [6]^thread.Thread
	for &worker in threads {
		worker = thread.create_and_start_with_poly_data(&crowd, proc(crowd: ^Crowd) {
			for _ in 0 ..< 50 {
				workspace.visit_in_bulk(&crowd.reader, crowd.path, crowd, proc(file: ^syntax.File, crowd: ^Crowd) {
					inside := sync.atomic_add(&crowd.inside, 1) + 1
					for peak := sync.atomic_load(&crowd.peak); inside > peak; peak = sync.atomic_load(&crowd.peak) {
						sync.atomic_compare_exchange_strong(&crowd.peak, peak, inside)
					}
					thread.yield()
					sync.atomic_add(&crowd.visits, len(syntax.tree(file).decls))
					sync.atomic_sub(&crowd.inside, 1)
				})
			}
			free_all(context.temp_allocator)
		})
	}
	for worker in threads {
		thread.join(worker)
		thread.destroy(worker)
	}
	testing.expect_value(t, crowd.visits, 300)
	testing.expect_value(t, crowd.peak, 2)
	testing.expect(t, workspace.visit_in_bulk(&crowd.reader, join(directory, "missing.odin"), &crowd, proc(file: ^syntax.File, crowd: ^Crowd) {}) == false)
}

@(test)
visiting_many_files_keeps_only_the_budget_in_memory :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Peak :: struct {
		pool: ^arenas.Pool,
		live: int,
	}
	disk: Disk
	open_disk(t, &disk, "\n=== a.odin\npackage a\n=== b.odin\npackage b\n=== c.odin\npackage c\n=== d.odin\npackage d\n")
	defer close_disk(t, &disk)
	disk.sources.budget = 1
	view := snapshot.View{sources = &disk.sources}
	files := snapshot.begin_files(&view)
	defer snapshot.end_files(&files)
	peak := Peak{&disk.pool, 0}
	for name in ([]string{"a.odin", "b.odin", "c.odin", "d.odin"}) {
		visited := snapshot.visit_file(&files, join(disk.directory, name), &peak, proc(file: ^syntax.File, peak: ^Peak) {
			_ = syntax.tree(file)
			peak.live = max(peak.live, arenas.live_count(peak.pool))
		})
		testing.expect(t, visited)
	}
	testing.expect_value(t, peak.live, 1)
}

@(test)
a_tree_parsed_after_loading_also_makes_room :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	disk: Disk
	open_disk(t, &disk, "\n=== a.odin\npackage a\n=== b.odin\npackage b\n")
	defer close_disk(t, &disk)
	first := workspace.load_source(&disk.sources, join(disk.directory, "a.odin"))
	_ = syntax.tree(first)
	workspace.return_source(&disk.sources, first)
	one_tree := workspace.loaded_memory(&disk.sources)
	disk.sources.budget = one_tree + one_tree / 2

	second := workspace.load_source(&disk.sources, join(disk.directory, "b.odin"))
	testing.expect(t, workspace.is_source_loaded(&disk.sources, join(disk.directory, "a.odin")), "the unparsed file should still fit")
	_ = syntax.tree(second)
	workspace.return_source(&disk.sources, second)
	testing.expect(t, !workspace.is_source_loaded(&disk.sources, join(disk.directory, "a.odin")))
	testing.expect(t, workspace.is_source_loaded(&disk.sources, join(disk.directory, "b.odin")))
}

@(test)
an_environment_that_points_nowhere_is_ignored :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	root, problem := workspace.find_odin_root("", "/no/such/odin")
	testing.expect_value(t, problem, "")
	testing.expect(t, os.is_directory(join(root.canonical, "core", "fmt")), root.canonical)
}

@(test)
a_file_created_without_a_report_joins_its_package :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	pool: arenas.Pool
	arenas.init(&pool, workspace.LISTINGS_ARENA_LIMITS)
	defer arenas.destroy(&pool)
	listings := workspace.create_listings(&pool, workspace.host_target(), nil)
	defer workspace.release_listings(listings)

	testing.expect_value(t, len(workspace.package_files(listings, directory)), 1)
	testkit.write_file(directory, "player.odin", "package game\n")
	testing.expect_value(t, len(workspace.package_files(listings, directory)), 2)
}

@(test)
renamed_folders_count_as_a_change_and_free_their_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	disk: Disk
	open_disk(t, &disk, "package game\n")
	defer close_disk(t, &disk)
	sources := &disk.sources
	aliases := []workspace.Root_Alias{{given = "/opened", canonical = disk.directory}}
	path := join(disk.directory, "main.odin")
	held := workspace.load_source(sources, path)
	before := workspace.changes_in(sources, disk.directory)

	workspace.use_aliases(sources, aliases)
	testing.expect(t, workspace.changes_in(sources, disk.directory) != before)
	testing.expect_value(t, workspace.loaded_memory(sources), 0)
	workspace.return_source(sources, held)
	testing.expect_value(t, workspace.loaded_memory(sources), 0)

	renamed := workspace.load_source(sources, path)
	defer workspace.return_source(sources, renamed)
	testing.expect_value(t, renamed.uri, "file:///opened/main.odin")
	after := workspace.changes_in(sources, disk.directory)
	workspace.use_aliases(sources, aliases)
	testing.expect_value(t, workspace.changes_in(sources, disk.directory), after)
}

@(test)
a_link_to_a_missing_file_is_not_a_change :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	disk: Disk
	open_disk(t, &disk, "package game\n")
	defer close_disk(t, &disk)
	path := join(disk.directory, "missing.odin")
	testing.expect(t, workspace.load_source(&disk.sources, path) == nil)
	before := workspace.changes_in(&disk.sources, disk.directory)
	testing.expect(t, workspace.load_source(&disk.sources, path) == nil)
	testing.expect_value(t, workspace.changes_in(&disk.sources, disk.directory), before)
}

@(test)
a_survey_lists_the_files_and_sizes_of_every_package_at_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project, _ := testkit.parse_project("\n=== main.odin\npackage main\n=== game/player.odin\npackage game\n=== game/enemy_windows.odin\npackage game\n=== game/notes.txt\nhello\n")
	directory := testkit.create_directory(project)
	defer testkit.remove_directory(directory)

	found := make([dynamic]string)
	for pkg in workspace.survey_packages(directory) {
		for file in pkg.files {
			append(&found, fmt.tprintf("%s %s %d", pkg.name, testkit.slashed(strings.trim_prefix(file.path, directory)), file.size))
		}
	}
	expect_lines(t, found[:], {
		fmt.tprintf(" /main.odin %d", len("package main\n")),
		fmt.tprintf("game /game/enemy_windows.odin %d", len("package game\n")),
		fmt.tprintf("game /game/player.odin %d", len("package game\n")),
	})
}

@(test)
many_changed_paths_are_resolved_like_single_ones :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory({})
	defer testkit.remove_directory(directory)
	elsewhere := testkit.create_directory({})
	defer testkit.remove_directory(elsewhere)
	testkit.write_file(directory, "main.odin", "package main\n")
	testkit.write_file(elsewhere, "shared.odin", "package shared\n")
	testing.expect_value(t, testkit.create_link(join(elsewhere, "shared.odin"), join(directory, "linked.odin")), nil)
	testing.expect_value(t, testkit.create_link(elsewhere, join(directory, "folder")), nil)
	directories := make(map[string]string)
	for name in ([]string{"main.odin", "linked.odin", "folder", "folder/shared.odin", "folder/missing.odin", "gone/missing.odin", "main.odin"}) {
		path := join(directory, name)
		testing.expect_value(t, workspace.canonical_path_of_change(&directories, path), workspace.canonical_path(path))
	}
}

@(test)
a_path_is_inside_a_folder_whichever_separator_it_uses :: proc(t: ^testing.T) {
	testing.expect(t, workspace.is_inside(`C:\project\game\main.odin`, `C:\project\game`), "a Windows path inside a Windows folder")
	testing.expect(t, workspace.is_inside("/project/game/main.odin", "/project/game"), "a POSIX path inside a POSIX folder")
	testing.expect(t, !workspace.is_inside(`C:\project\game2\main.odin`, `C:\project\game`), "a sibling that starts the same way")
	testing.expect(t, !workspace.is_inside(`C:\project\gamer`, `C:\project\game`), "a name that only starts the same way")
}

@(test)
a_root_ends_in_a_separator_and_holds_everything_below_it :: proc(t: ^testing.T) {
	for c in ([][2]string{{`D:\`, `D:\game\main.odin`}, {`D:\`, `D:\`}, {`\\server\share\`, `\\server\share\game`}, {"/", "/game"}}) {
		testing.expectf(t, workspace.is_inside(c[1], c[0]), "%q is not inside %q", c[1], c[0])
	}
	testing.expect(t, !workspace.is_inside(`D:\`, `D:\game`), "a root inside its own folder")
}

@(private = "file")
ROOT :: `C:\` when ODIN_OS == .Windows else "/"

@(test)
the_folder_of_a_file_in_a_root_is_that_root :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows {
		cases := [][2]string{{`D:\main.odin`, `D:\`}, {`D:\game\main.odin`, `D:\game`}, {`\\server\share\main.odin`, `\\server\share\`}, {`\\server\share\`, `\\server\share\`}}
	} else {
		cases := [][2]string{{"/main.odin", "/"}, {"/game/main.odin", "/game"}, {"/", "/"}}
	}
	for c in cases {
		testing.expect_value(t, workspace.directory_of(c[0]), c[1])
		testing.expect_value(t, workspace.directory_of(c[0]), os.dir(c[0]))
	}
}

@(test)
looking_for_excluded_folders_ends_at_a_network_share :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows {
		testing.set_fail_timeout(t, 10 * time.Second)
		for root in ([]string{`\\server\share\`, `\\server\share`}) {
			testing.expect(t, workspace.is_excluded({"lib"}, root, `\\server\share\lib\inner`))
			testing.expect(t, !workspace.is_excluded({"build"}, root, `\\server\share\lib\inner`))
		}
	}
}

@(test)
the_disk_spells_a_network_share_like_any_other_root :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows {
		context.allocator = context.temp_allocator
		share :: `\\localhost\C$`
		if os.is_directory(share) {
			testing.expect_value(t, workspace.canonical_path(share), share + `\`)
			testing.expect_value(t, workspace.canonical_path(share + `\Windows`), share + `\Windows`)
		}
	}
}

@(test)
a_relative_path_leads_from_any_folder_to_any_other_on_its_drive :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Case :: struct {
		from, to, relative: string,
		is_reachable:       bool,
	}
	when ODIN_OS == .Windows {
		cases := []Case{
			{`D:\`, `D:\libs\kit`, "libs/kit", true},
			{`D:\`, `D:\`, "", true},
			{`D:\game`, `D:\`, "..", true},
			{`D:\game`, `D:\libs\kit`, "../libs/kit", true},
			{`D:\game\ui`, `D:\game`, "..", true},
			{`D:\game`, `D:\game2`, "../game2", true},
			{`d:\game`, `D:\libs`, "../libs", true},
			{`\\server\share\`, `\\server\share\libs\kit`, "libs/kit", true},
			{`\\server\share\game`, `\\server\share\libs`, "../libs", true},
			{`C:\work`, `D:\game\main.odin`, "", false},
			{`\\server\share\game`, `\\server\other\game`, "", false},
			{`C:\work`, `\\server\share\game`, "", false},
		}
	} else {
		cases := []Case{
			{"/", "/libs/kit", "libs/kit", true},
			{"/", "/", "", true},
			{"/game", "/", "..", true},
			{"/game", "/libs/kit", "../libs/kit", true},
			{"/game", "/game2", "../game2", true},
			{"/:game", "/x:libs", "../x:libs", true},
		}
	}
	for c in cases {
		relative, is_reachable := workspace.relative_path(c.from, c.to)
		testing.expectf(t, relative == c.relative && is_reachable == c.is_reachable, "from %q to %q: got %q, %v", c.from, c.to, relative, is_reachable)
	}
}

@(test)
an_unsaved_file_in_a_root_belongs_to_its_package :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	pool: arenas.Pool
	arenas.init(&pool, workspace.LISTINGS_ARENA_LIMITS)
	defer arenas.destroy(&pool)
	unsaved := join(ROOT, "ravenls_unsaved.odin")
	listings := workspace.create_listings(&pool, workspace.host_target(), {unsaved})
	defer workspace.release_listings(listings)
	files := workspace.package_files(listings, workspace.directory_of(unsaved))
	testing.expectf(t, slice.contains(files, unsaved), "%q is not in %v", unsaved, files)
}

@(test)
a_collection_can_be_a_root :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	settings := workspace.Settings{}
	settings.collections = {{"kit", ROOT}}
	testing.expect_value(t, workspace.import_path_of(&settings, join(ROOT, "ui")), "kit:ui")
	testing.expect_value(t, workspace.import_path_of(&settings, ROOT), "kit:.")
	testing.expect(t, workspace.is_library(&settings, join(ROOT, "ui")))
	inside, is_inside := index.path_inside(ROOT, join(join(ROOT, "ui"), "text"))
	testing.expect(t, is_inside)
	testing.expect_value(t, inside, "ui/text")
}

@(test)
a_link_stands_for_the_folder_or_file_it_points_to :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	folder := testkit.path_in(directory, "real")
	testing.expect_value(t, os.make_directory(folder), nil)
	testkit.write_file(directory, "real/main.odin", "package real\n")
	folder_link := testkit.path_in(directory, "link")
	testing.expect_value(t, testkit.create_link(folder, folder_link), nil)
	testing.expect_value(t, workspace.canonical_path(folder_link), workspace.canonical_path(folder))
	file_link := testkit.path_in(directory, "main.odin")
	testing.expect_value(t, testkit.create_link(testkit.path_in(folder, "main.odin"), file_link), nil)
	testing.expect_value(t, workspace.canonical_path(file_link), workspace.canonical_path(testkit.path_in(folder, "main.odin")))
}

@(test)
walking_up_from_a_path_ends_at_the_root_of_its_drive :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	start := workspace.canonical_path(directory)
	previous: string
	for folder := start; folder != previous; folder = workspace.directory_of(folder) {
		testing.expectf(t, os.is_absolute_path(folder), "%q is not an absolute path", folder)
		previous = folder
	}
}

@(test)
the_odin_root_is_written_the_way_the_disk_spells_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("=== odin/base/a.odin\npackage a\n=== odin/core/b.odin\npackage b\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	linked := testkit.path_in(directory, "linked")
	testing.expect_value(t, testkit.create_link(testkit.path_in(directory, "odin"), linked), nil)
	expected := workspace.canonical_path(testkit.path_in(directory, "odin"))
	configured, _ := workspace.find_odin_root(linked, "")
	testing.expect_value(t, configured.canonical, expected)
	from_environment, _ := workspace.find_odin_root("", linked)
	testing.expect_value(t, from_environment.canonical, expected)
}

@(test)
an_unchanged_listing_of_a_fresh_folder_is_kept :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("=== game/a.odin\npackage game\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	pool: arenas.Pool
	arenas.init(&pool, workspace.LISTINGS_ARENA_LIMITS)
	defer arenas.destroy(&pool)
	listings := workspace.create_listings(&pool, workspace.host_target(), nil)
	defer workspace.release_listings(listings)
	game := testkit.path_in(directory, "game")
	first := workspace.package_files(listings, game)
	second := workspace.package_files(listings, game)
	testing.expect_value(t, len(second), 1)
	testing.expect(t, raw_data(first) == raw_data(second), "the same files were listed into new memory")
}

@(test)
a_file_rewritten_with_the_same_stamp_right_after_is_read_again :: proc(t: ^testing.T) {
	expect_reread(t, 0, "package game\nX :: 2\n")
}

@(test)
a_stamp_far_in_the_future_is_trusted_like_an_old_one :: proc(t: ^testing.T) {
	expect_reread(t, time.Hour, "package game\nX :: 1\n")
}

@(private = "file")
expect_reread :: proc(t: ^testing.T, ahead: time.Duration, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	path := testkit.path_in(directory, "a.odin")
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	sources: workspace.Sources
	workspace.init_sources(&sources, &pool)
	defer workspace.destroy_sources(&sources)
	stamp := time.time_add(time.now(), ahead)
	testkit.write_file(directory, "a.odin", "package game\nX :: 1\n")
	testing.expect_value(t, os.change_times(path, stamp, stamp), nil, loc = loc)
	first := workspace.load_source(&sources, path)
	defer syntax.release(first)
	unchanged := workspace.load_source(&sources, path)
	defer syntax.release(unchanged)
	testing.expect_value(t, unchanged.id, first.id, loc = loc)
	testkit.write_file(directory, "a.odin", "package game\nX :: 2\n")
	testing.expect_value(t, os.change_times(path, stamp, stamp), nil, loc = loc)
	second := workspace.load_source(&sources, path)
	defer syntax.release(second)
	testing.expect_value(t, second.text, expected, loc = loc)
}

@(test)
a_package_whose_only_file_is_held_open_is_still_walked :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("=== game/a.odin\npackage game\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	when ODIN_OS == .Windows {
		lock, lock_error := testkit.make_unreadable(testkit.path_in(directory, "game/a.odin"))
		testing.expect_value(t, lock_error, nil)
		defer testkit.make_readable(lock)
		settings := workspace.Settings{}
		settings.roots = {directory}
		walk: workspace.Package_Walk
		workspace.begin_walk(&walk, &settings)
		defer workspace.end_walk(&walk)
		found: [dynamic]string
		for {
			folder, progress := workspace.next_package(&walk)
			if progress != .Found {
				break
			}
			append(&found, folder)
		}
		testing.expectf(t, slice.contains(found[:], testkit.path_in(directory, "game")), "the walk found %v", found[:])
	}
}

@(test)
walking_up_from_a_network_share_never_leaves_it :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows {
		previous: string
		for folder := `\\server\share\a\b`; folder != previous; folder = workspace.directory_of(folder) {
			testing.expectf(t, os.is_absolute_path(folder), "%q is not an absolute path", folder)
			previous = folder
		}
	}
}

@(test)
a_file_being_read_can_still_be_renamed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("=== a.odin\npackage a\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	old, new := testkit.path_in(directory, "a.odin"), testkit.path_in(directory, "b.odin")
	handle, open_error := workspace.open_for_reading(old)
	testing.expect_value(t, open_error, nil)
	defer os.close(handle)
	testing.expect_value(t, os.rename(old, new), nil)
}

@(test)
a_config_that_is_briefly_held_open_is_still_replaced :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("=== ravenls.json\n{}\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	path := testkit.path_in(directory, "ravenls.json")
	handle, open_error := os.open(path)
	testing.expect_value(t, open_error, nil)
	reader := thread.create_and_start_with_data(handle, proc(data: rawptr) {
		time.sleep(50 * time.Millisecond)
		os.close((^os.File)(data))
	})
	defer thread.destroy(reader)
	testing.expect_value(t, workspace.write_config(path, "{\"collections\": {}}\n"), "")
	thread.join(reader)
}
