package unit_tests

import "../../src/arenas"
import "../../src/workspace"
import "../testkit"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
Project :: struct {
	directory: string,
	pool:      arenas.Pool,
	settings:  ^workspace.Settings,
}

@(private = "file")
open_project :: proc(project: ^Project, config: string) {
	files, _ := testkit.parse_project(strings.concatenate({"\n=== ravenls.json5\n", config, "\n"}))
	project.directory = testkit.create_directory(files)
	arenas.init(&project.pool, workspace.SETTINGS_ARENA_LIMITS)
	project.settings = workspace.load_settings(&project.pool, {project.directory})
}

@(private = "file")
close_project :: proc(t: ^testing.T, project: ^Project) {
	workspace.release_settings(project.settings)
	testing.expect_value(t, arenas.live_count(&project.pool), 0)
	arenas.destroy(&project.pool)
	testkit.remove_directory(project.directory)
}

@(private = "file")
TWO_PROFILES :: `{
	"target": "darwin_arm64",
	"defines": {"SHARED": 1, "LEVEL": 1},
	"check_flags": ["-vet"],
	"profiles": {
		"tools": {"defines": {"EDITOR": true}},
		"game": {"target": "windows_amd64", "defines": {"LEVEL": 2}, "check_flags": ["-debug"]},
	},
	"default_profile": "tools",
}`

@(test)
without_profiles_the_top_level_settings_are_the_only_configuration_of_the_project :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(&project, `{"target": "darwin_arm64", "defines": {"A": 1}}`)
	defer close_project(t, &project)

	settings := project.settings
	testing.expect_value(t, len(settings.problems), 0)
	testing.expect_value(t, settings.project_count, 1)
	testing.expect_value(t, settings.configurations[0].profile, "")
	testing.expect_value(t, settings.configurations[0].target, settings.target)
	testing.expect(t, slice.equal(settings.configurations[0].defines, []workspace.Define{{"A", "1"}}))
}

@(test)
the_default_profile_is_active_and_the_others_follow_by_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(&project, TWO_PROFILES)
	defer close_project(t, &project)

	settings := project.settings
	testing.expectf(t, len(settings.problems) == 0, "%q", settings.problems)
	testing.expect_value(t, settings.profile, "tools")
	testing.expect_value(t, settings.target.name, "darwin_arm64")
	testing.expect(t, slice.equal(settings.defines, []workspace.Define{{"EDITOR", "true"}, {"LEVEL", "1"}, {"SHARED", "1"}}))
	testing.expect(t, slice.equal(settings.check_flags, []string{"-vet"}))
	testing.expect_value(t, settings.project_count, 2)
	testing.expect_value(t, settings.configurations[0].profile, "tools")

	game := settings.configurations[1]
	testing.expect_value(t, game.profile, "game")
	testing.expect_value(t, game.target.name, "windows_amd64")
	testing.expect(t, slice.equal(game.defines, []workspace.Define{{"LEVEL", "2"}, {"SHARED", "1"}}))
	testing.expect(t, slice.equal(game.check_flags, []string{"-vet", "-debug"}))
}

@(test)
without_a_default_profile_the_top_level_settings_stay_active :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(&project, `{"target": "darwin_arm64", "profiles": {"game": {"target": "windows_amd64"}}}`)
	defer close_project(t, &project)

	settings := project.settings
	testing.expect_value(t, settings.profile, "")
	testing.expect_value(t, settings.target.name, "darwin_arm64")
	testing.expect_value(t, settings.project_count, 2)
	testing.expect_value(t, settings.configurations[1].profile, "game")
}

@(test)
mistakes_in_profiles_are_explained :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {config, problem: string}{
		{`{"default_profile": "game"}`, `unknown profile "game"`},
		{`{"profiles": {"game": {"target": "amiga_68k"}}}`, `profile "game": unknown target "amiga_68k"`},
		{`{"profiles": {"game": {"defines": {"A": [1]}}}}`, `define "A" must be a number, a boolean or a string`},
		{`{"profiles": {"game": {"tagret": "linux_amd64"}}}`, `unknown setting "tagret"`},
		{`{"profiles": 3}`, `setting "profiles" has the wrong type`},
	}
	for c in cases {
		project: Project
		open_project(&project, c.config)
		defer close_project(t, &project)
		found := len(project.settings.problems) == 1 && strings.contains(project.settings.problems[0], c.problem)
		testing.expectf(t, found, "%s: expected a problem about %q, got %q", c.config, c.problem, project.settings.problems)
	}
}

@(test)
a_file_gets_the_first_configuration_that_compiles_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(&project, `{"target": "darwin_arm64", "defines": {"A": 1}, "profiles": {"server": {"target": "freebsd_amd64"}}}`)
	defer close_project(t, &project)

	settings := project.settings
	chosen :: proc(settings: ^workspace.Settings, name: string) -> (configuration: workspace.Configuration, ok: bool) {
		index := workspace.configuration_for(settings, name, nil) or_return
		return settings.configurations[index], true
	}
	here, _ := chosen(settings, "player.odin")
	testing.expect_value(t, here.target.name, "darwin_arm64")
	posix, _ := chosen(settings, "player_freebsd.odin")
	testing.expect_value(t, posix.profile, "server")
	windows, has_windows := chosen(settings, "player_windows.odin")
	testing.expect(t, has_windows)
	testing.expect_value(t, windows.profile, "")
	testing.expect_value(t, windows.target.name, "windows_amd64")
	testing.expect(t, slice.equal(windows.defines, []workspace.Define{{"A", "1"}}))
	_, has_any := chosen(settings, "_hidden.odin")
	testing.expect(t, !has_any)
}

@(test)
a_configuration_has_settings_that_live_as_long_as_the_project_ones :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(&project, TWO_PROFILES)
	defer close_project(t, &project)

	settings := project.settings
	testing.expect_value(t, workspace.settings_of_configuration(settings, 0), settings)
	game := workspace.settings_of_configuration(settings, 1)
	testing.expect_value(t, game.target.name, "windows_amd64")
	testing.expect_value(t, game.profile, "game")
	testing.expect_value(t, game.odin_root, settings.odin_root)
	testing.expect_value(t, workspace.settings_of_configuration(game, 1), game)
	testing.expect_value(t, workspace.settings_of_configuration(game, 0), settings)
	kept := workspace.retain_settings(game)
	workspace.release_settings(settings)
	testing.expect_value(t, arenas.live_count(&project.pool), 1)
	testing.expect_value(t, kept.profile, "game")
	workspace.retain_settings(settings)
	workspace.release_settings(kept)
}

@(test)
a_build_that_an_earlier_one_already_covers_is_a_repeat :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project: Project
	open_project(&project, `{"target": "darwin_arm64", "profiles": {"a": {}, "b": {"defines": {"B": true}}, "c": {"defines": {"B": true}}, "d": {"target": "windows_amd64"}}, "default_profile": "a"}`)
	defer close_project(t, &project)

	repeats := make([dynamic]string)
	for i in 0 ..< project.settings.project_count {
		if workspace.repeats_a_build(project.settings, i) {
			append(&repeats, project.settings.configurations[i].profile)
		}
	}
	testing.expectf(t, slice.equal(repeats[:], []string{"c"}), "got %v", repeats[:])
	of_b := workspace.settings_of_configuration(project.settings, 2)
	testing.expect(t, !workspace.repeats_a_build(of_b, of_b.configuration_index), "the build being read is no repeat")
	testing.expect(t, workspace.repeats_a_build(of_b, 1), "b is what is being read")
}
