#+build darwin, linux
package integration_tests

import "../testkit"
import "core:fmt"
import "core:os"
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
	testkit.write_file(project.directory, "compiler/odin", fmt.tprintf("#!/bin/sh\nexport ODIN_ROOT='%s'\nodin='%s/odin'\n%s", ODIN_ROOT, ODIN_ROOT, script))
	for folder in ([]string{"base", "core", "vendor"}) {
		testkit.create_link(testkit.path_in(ODIN_ROOT, folder, context.temp_allocator), project.directory, testkit.join_source("compiler/", folder))
	}
	error := os.chmod(testkit.path_in(project.directory, "compiler/odin", context.temp_allocator), os.perm(0o755))
	fmt.assertf(error == nil, "could not make the compiler executable: %v", error)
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
	testing.expect_value(t, answer.messages, "failed: The code kept changing while it was checked, so the errors of the compiler are incomplete. Check again.\n")
}
