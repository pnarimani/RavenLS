#+build darwin, linux
package integration_tests

import "../testkit"
import "core:testing"

@(private = "file")
open_project_with_compiler :: proc(t: ^testing.T, script: string) -> testkit.Checked_Project {
	project := testkit.open_checked_project(t, `
=== game/ravenls.json
{"odin_root": "../compiler"}
=== game/game.odin
package game

x := missing
`)
	testkit.create_compiler(project.directory, script)
	return project
}

@(test)
a_file_saved_during_a_check_is_checked_again :: proc(t: ^testing.T) {
	project := open_project_with_compiler(t, `
"$odin" "$@"
status=$?
if [ "$1" = check ] && [ ! -e saved ]; then
	touch saved
	printf 'package game\n\n// one\n// two\nx := missing\n' > game.odin
fi
exit $status
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {folder = "game", output = `
game.odin:5:6: error: Undeclared name: missing
1 error in 1 file
`, exit_code = 1})
}

@(test)
a_check_gives_up_on_code_that_never_stops_changing :: proc(t: ^testing.T) {
	project := open_project_with_compiler(t, `
"$odin" "$@"
status=$?
if [ "$1" = check ]; then
	echo '// more' >> game.odin
fi
exit $status
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil, "game")
	testing.expect_value(t, answer.exit_code, 2)
	testing.expect_value(t, answer.messages, "failed: The code kept changing while it was checked, so this is incomplete. Check again.\n")
}

@(private = "file")
expect_restart :: proc(t: ^testing.T, change, output: string, loc := #caller_location) {
	project := testkit.open_checked_project(t, `
=== game/ravenls.json
{"odin_root": "../compiler"}
=== game/game.odin
package game

x := y
=== game/more.odin
package game

y := 1
`)
	defer testkit.close_checked_project(project)
	testkit.create_compiler(project.directory, testkit.join_source(`
"$odin" "$@"
status=$?
if [ "$1" = check ] && [ ! -e saved ]; then
	touch saved
	`, change, `
fi
exit $status
`))
	testkit.expect_check(project, {folder = "game", output = output, exit_code = 1}, loc)
}

@(test)
an_error_saved_into_a_correct_file_during_a_check_is_found :: proc(t: ^testing.T) {
	expect_restart(t, `printf 'package game\n\ny := missing\n' > more.odin`, `
more.odin:3:6: error: Undeclared name: missing
1 error in 2 files
`)
}

@(test)
a_file_deleted_during_a_check_is_missed_afterwards :: proc(t: ^testing.T) {
	expect_restart(t, `rm more.odin`, `
game.odin:3:6: error: Undeclared name: y
1 error in 1 file
`)
}

@(test)
a_file_created_during_a_check_is_checked_too :: proc(t: ^testing.T) {
	expect_restart(t, `printf 'package game\n\nz := missing\n' > new.odin`, `
new.odin:3:6: error: Undeclared name: missing
1 error in 3 files
`)
}

@(test)
a_mistake_with_coroutines_saved_during_a_check_is_found :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, testkit.join_source(`
=== ravenls.json
{"odin_root": "compiler", "exclude": ["compiler"]}
=== game/game.odin
package game

import "../co"

run :: proc() {
	co.wait(1)
}

close :: proc() {}
`, testkit.COROUTINE_LIBRARY))
	defer testkit.close_checked_project(project)
	testkit.create_compiler(project.directory, `
"$odin" "$@"
status=$?
if [ "$1" = check ] && [ ! -e saved ]; then
	touch saved
	sleep 1
	sed -i.old 's/	co.wait/	defer close()\
	co.wait/' game/game.odin
fi
exit $status
`)
	testkit.expect_check(project, {output = `
game/game.odin:6:2: warning: This is skipped if the coroutine is stopped while it is paused
    game/game.odin:7:2: The coroutine can pause here
1 warning in 3 files
`, exit_code = 1})
}

@(test)
a_folder_created_during_a_check_is_checked_too :: proc(t: ^testing.T) {
	expect_restart(t, `mkdir other && printf 'package other\n\nz := missing\n' > other/other.odin`, `
other/other.odin:3:6: error: Undeclared name: missing
1 error in 3 files
`)
}

@(private = "file")
expect_change :: proc(t: ^testing.T, command, change, output: string, exit_code: int, loc := #caller_location) {
	project := testkit.open_checked_project(t, testkit.join_source(`
=== ravenls.json
{"odin_root": "compiler", "exclude": ["compiler"]}
=== game/game.odin
package game
=== other/other.odin
package other
`, testkit.COROUTINE_LIBRARY))
	defer testkit.close_checked_project(project)
	testkit.create_compiler(project.directory, testkit.join_source(`
cd "$(dirname "$0")/.."
if [ "$1" = `, command, ` ] && [ ! -e saved ]; then
	touch saved
	`, change, `
fi
exec "$odin" "$@"
`))
	testkit.expect_check(project, {output = output, exit_code = exit_code}, loc)
}

@(test)
a_folder_deleted_during_a_check_does_not_make_it_fail :: proc(t: ^testing.T) {
	expect_change(t, "check", "rm -r other", "No problems in 3 files\n", 0)
}

@(test)
a_file_created_before_the_compiler_starts_is_searched_for_mistakes :: proc(t: ^testing.T) {
	expect_change(t, "help", `printf 'package game\n\nimport "../co"\n\nrun :: proc() {\n\tdefer close()\n\tco.wait(1)\n}\n\nclose :: proc() {}\n' > game/new.odin`, `
game/new.odin:6:2: warning: This is skipped if the coroutine is stopped while it is paused
    game/new.odin:7:2: The coroutine can pause here
1 warning in 5 files
`, 1)
}

@(test)
settings_that_change_during_a_check_apply_to_it :: proc(t: ^testing.T) {
	expect_change(t, "check", `echo '{"odin_root": "compiler", "exclude": ["compiler", "other"]}' > ravenls.json`, "No problems in 3 files\n", 0)
}
