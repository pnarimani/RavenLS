package unit_tests

import "../../src/workspace"
import "core:testing"

@(test)
file_uris_and_paths_convert_both_ways :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Case :: struct {
		uri, path: string,
	}
	when ODIN_OS == .Windows {
		cases := []Case{
			{"file:///c%3A/me/main.odin", `c:\me\main.odin`},
			{"file:///C%3A/me/my%20game/gr%C3%B6%C3%9Fe%23%3F.odin", `C:\me\my game\größe#?.odin`},
			{"file:///D%3A/", `D:\`},
			{"file://server/share/my%20game/main.odin", `\\server\share\my game\main.odin`},
			{"file://server/share/", `\\server\share\`},
			{"file://wsl%24/Ubuntu/home/main.odin", `\\wsl$\Ubuntu\home\main.odin`},
			{"file://localhost/C%24/main.odin", `\\localhost\C$\main.odin`},
		}
	} else {
		cases := []Case{
			{"file:///home/me/main.odin", "/home/me/main.odin"},
			{"file:///home/me/my%20game/gr%C3%B6%C3%9Fe%23%3F.odin", "/home/me/my game/größe#?.odin"},
		}
	}
	for c in cases {
		path, is_file := workspace.path_from_uri(c.uri)
		testing.expect(t, is_file)
		testing.expect_value(t, path, c.path)
		testing.expect_value(t, workspace.uri_from_path(path), c.uri)
	}
}

@(test)
differently_spelled_uris_lead_to_the_same_path :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	when ODIN_OS == .Windows {
		expect_same_path(t, `C:\a\b(c).odin`, {"file:///C:/a/b(c).odin", "file:///C%3A/a/b%28c%29.odin", "file://localhost/C:/a/b(c).odin", "file:///C:/a/x/../b(c).odin"})
		expect_same_path(t, `\\server\share\a.odin`, {"file://server/share/a.odin", "file:////server/share/a.odin", "file://server/share/x/../a.odin"})
	} else {
		expect_same_path(t, "/a/b(c).odin", {"file:///a/b(c).odin", "file:///a/b%28c%29.odin", "file://localhost/a/b(c).odin", "file:///a/x/../b(c).odin"})
	}
}

@(private = "file")
expect_same_path :: proc(t: ^testing.T, expected: string, uris: []string, loc := #caller_location) {
	for uri in uris {
		path, is_file := workspace.path_from_uri(uri)
		testing.expect(t, is_file, loc = loc)
		testing.expect_value(t, path, expected, loc = loc)
	}
}

@(test)
uris_that_are_not_files_name_themselves :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	path, is_file := workspace.path_from_uri("untitled:Untitled-1")
	testing.expect(t, !is_file)
	testing.expect_value(t, path, "untitled:Untitled-1")
	testing.expect_value(t, workspace.uri_from_path(path), "untitled:Untitled-1")
}

@(test)
broken_percent_escapes_are_kept_as_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	when ODIN_OS == .Windows {
		expect_same_path(t, `C:\a%2\b%zz`, {"file:///C:/a%2/b%zz"})
	} else {
		expect_same_path(t, "/a%2/b%zz", {"file:///a%2/b%zz"})
	}
}
