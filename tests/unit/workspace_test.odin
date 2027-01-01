package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/index"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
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
=== ravenls.json5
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
custom_attributes_are_read_for_every_profile :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, "\n=== ravenls.json5\n{\"custom_attributes\": [\"serialized\", \"_hot2\", \"größe\"], \"profiles\": {\"game\": {}}, \"default_profile\": \"game\"}\n")
	defer close_project(&project)

	settings := project.settings
	testing.expectf(t, len(settings.problems) == 0, "%q", settings.problems)
	for i in 0 ..< len(settings.configurations) {
		variant := workspace.settings_of_configuration(settings, i)
		testing.expect(t, slice.equal(variant.custom_attributes, []string{"serialized", "_hot2", "größe"}))
	}
}

@(test)
a_custom_attribute_that_is_not_a_name_is_left_out :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for name in ([]string{"", "1st", "a-b", "a,b", "a b", "@(hot)"}) {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json5\n{\"custom_attributes\": [\"", name, "\", \"hot\"]}\n"}))
		defer close_project(&project)
		settings := project.settings
		expected := fmt.tprintf(`%q in "custom_attributes" is not a name`, name)
		testing.expectf(t, len(settings.problems) == 1 && strings.contains(settings.problems[0], expected), "%q: got %q", name, settings.problems)
		testing.expectf(t, slice.equal(settings.custom_attributes, []string{"hot"}), "%q: got %q", name, settings.custom_attributes)
	}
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
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json5\n", c.config, "\n"}))
		defer close_project(&project)
		testing.expectf(t, project.settings.hints == c.places, "%s: expected %v, got %v", c.config, c.places, project.settings.hints)
		testing.expectf(t, len(project.settings.problems) == 0, "%s: %q", c.config, project.settings.problems)
	}
}

@(test)
the_old_setting_for_coroutines_is_ignored :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for value in ([]string{"true", "false", "null", "3", `"on"`, "{}"}) {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json5\n{\"warn_about_coroutines\": ", value, ", \"exclude\": [\"old\"]}\n"}))
		defer close_project(&project)
		testing.expectf(t, len(project.settings.problems) == 0, "%s: %q", value, project.settings.problems)
		testing.expectf(t, len(project.settings.excluded) == 1, "%s: the other settings were lost", value)
	}
}

@(test)
mistakes_in_the_configuration_are_explained :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {config, problem: string}{
		{`{"collections": `, "ravenls.json5 is not valid JSON5"},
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
		{`{"check_delay": {"battery": 300}}`, `setting "check_delay" must be between 0 and 5000`},
		{`{"inlay_hint_types": true}`, `unknown setting "inlay_hint_types"`},
		{`{"inlay_hints": {"loops": true}}`, `unknown setting "loops"`},
		{`{"inlay_hints": {"loop_types": 1}}`, `has the wrong type`},
	}
	for c in cases {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json5\n", c.config, "\n"}))
		defer close_project(&project)
		found := len(project.settings.problems) == 1 && strings.contains(testkit.slashed(project.settings.problems[0]), testkit.slashed(c.problem))
		testing.expectf(t, found, "%s: expected a problem about %q, got %q", c.config, c.problem, project.settings.problems)
	}
}

@(test)
a_check_delay_is_one_number_of_milliseconds :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Case :: struct {
		config:   string,
		expected: Maybe(time.Duration),
	}
	for c in ([]Case {
			{`{}`, nil},
			{`{"check_delay": null}`, nil},
			{`{"check_delay": 0}`, time.Duration(0)},
			{`{"check_delay": 700}`, 700 * time.Millisecond},
			{`{"check_delay": 9000}`, nil},
		}) {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ravenls.json5\n", c.config, "\n"}))
		defer close_project(&project)
		testing.expectf(t, project.settings.check_delay == c.expected, "%s: %v", c.config, project.settings.check_delay)
	}
}

@(test)
format_settings_that_are_null_count_as_unset :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(t, &project, "\n=== ravenls.json5\n{\"format\": {\"line_width\": null, \"braces\": null, \"tab_width\": 2.0}}\n")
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
=== ravenls.json5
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
imports_are_resolved_once_until_the_disk_changes :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory({})
	defer testkit.remove_directory(directory)
	first := join(directory, "first")
	second := join(directory, "second")
	linked := join(directory, "linked")
	testing.expect_value(t, os.make_directory(first), nil)
	testing.expect_value(t, os.make_directory(second), nil)
	testing.expect(t, testkit.create_link(first, linked) == nil)
	pool: arenas.Pool
	arenas.init(&pool, workspace.SETTINGS_ARENA_LIMITS)
	defer arenas.destroy(&pool)
	settings := workspace.load_settings(&pool, {directory})
	defer workspace.release_settings(settings)

	before, _ := workspace.resolve_import(settings, directory, "linked")
	testing.expect_value(t, os.remove(linked), nil)
	testing.expect(t, testkit.create_link(second, linked) == nil)
	remembered, _ := workspace.resolve_import(settings, directory, "linked")
	workspace.forget_resolved_imports(settings)
	after, _ := workspace.resolve_import(settings, directory, "linked")

	testing.expect_value(t, before, first)
	testing.expect_value(t, remembered, first)
	testing.expect_value(t, after, second)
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
=== ravenls.json5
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
an_environment_that_points_nowhere_is_ignored :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	root, problem := workspace.find_odin_root("", "/no/such/odin")
	testing.expect_value(t, problem, "")
	testing.expect(t, os.is_directory(join(root.canonical, "core", "fmt")), root.canonical)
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
	files, _ := testkit.parse_project("=== ravenls.json5\n{}\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	path := testkit.path_in(directory, "ravenls.json5")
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

@(test)
only_so_many_compiled_files_are_remembered :: proc(t: ^testing.T) {
	settings: workspace.Settings
	defer virtual.arena_destroy(&settings.compiled.arena)
	names := make(map[string]bool)
	names["here"] = true
	defer delete(names)
	for i in 1 ..= workspace.MAX_COMPILED_FILES + 1 {
		workspace.keep_compiled_file(&settings, syntax.File_Id(i), {true, names}, "here")
	}
	_, knows_the_first := workspace.compiled_name(&settings, 1, "here")
	last, knows_the_last := workspace.compiled_name(&settings, workspace.MAX_COMPILED_FILES + 1, "here")
	testing.expect(t, !knows_the_first)
	testing.expect(t, knows_the_last)
	testing.expect_value(t, last, workspace.Compiled_Name{true, true, true})
}

@(test)
settings_are_read_from_ravenls_json5_only :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Case :: struct {
		name:     string,
		expected: Maybe(time.Duration),
	}
	for c in ([]Case{{"ravenls.json5", 700 * time.Millisecond}, {"ravenls.json", nil}}) {
		project: Project
		open_project(t, &project, strings.concatenate({"\n=== ", c.name, "\n{check_delay: 700}\n"}))
		defer close_project(&project)
		testing.expectf(t, project.settings.check_delay == c.expected, "%s: expected %v, got %v", c.name, c.expected, project.settings.check_delay)
		testing.expectf(t, len(project.settings.problems) == 0, "%s: %q", c.name, project.settings.problems)
	}
}
