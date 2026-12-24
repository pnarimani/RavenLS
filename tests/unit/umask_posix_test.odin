#+build linux, darwin, freebsd, openbsd, netbsd
package unit_tests

import "../../src/workspace"
import "../testkit"
import "core:os"
import "core:sys/posix"
import "core:testing"

@(test)
a_new_settings_file_respects_the_umask :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	previous := posix.umask({.IWGRP, .IROTH, .IWOTH, .IXOTH})
	defer posix.umask(previous)
	path := testkit.path_in(directory, workspace.CONFIG_NAME)
	testing.expect_value(t, workspace.write_config(path, "{}"), "")
	info, error := os.stat(path, context.temp_allocator)
	testing.expect_value(t, error, nil)
	testing.expect_value(t, info.mode, os.Permissions{.Read_User, .Write_User, .Read_Group})
}
