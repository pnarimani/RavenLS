package unit_tests

import "../../src/workspace"
import "core:testing"

@(test)
file_uris_and_paths_convert_both_ways :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		context.allocator = context.temp_allocator
		cases := []struct {uri, path: string}{
			{"file:///home/me/main.odin", "/home/me/main.odin"},
			{"file:///home/me/my%20game/gr%C3%B6%C3%9Fe%23%3F.odin", "/home/me/my game/größe#?.odin"},
		}
		for c in cases {
			path, is_file := workspace.path_from_uri(c.uri)
			testing.expect(t, is_file)
			testing.expect_value(t, path, c.path)
			testing.expect_value(t, workspace.uri_from_path(path), c.uri)
		}
	}
}

@(test)
differently_spelled_uris_lead_to_the_same_path :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		context.allocator = context.temp_allocator
		for uri in ([]string{"file:///a/b(c).odin", "file:///a/b%28c%29.odin", "file://localhost/a/b(c).odin", "file:///a/x/../b(c).odin"}) {
			path, is_file := workspace.path_from_uri(uri)
			testing.expect(t, is_file)
			testing.expect_value(t, path, "/a/b(c).odin")
		}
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
	when ODIN_OS != .Windows {
		context.allocator = context.temp_allocator
		path, _ := workspace.path_from_uri("file:///a%2/b%zz")
		testing.expect_value(t, path, "/a%2/b%zz")
	}
}
