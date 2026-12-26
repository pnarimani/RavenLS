package testkit

import "../../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

NEW_COMPILER_HELP :: "\t-json-errors\n\t-overlay:<filename>\n\t-workspace\n"
OLD_COMPILER_HELP :: "\t-json-errors\n"

install_fake_compiler :: proc(client: ^Client, script: string, help := NEW_COMPILER_HELP) {
	for directory in ([]string{"odin/base", "odin/core"}) {
		path := path_in(client.directory, directory, context.temp_allocator)
		if !os.exists(path) {
			_ = os.make_directory_all(path)
		}
	}
	replace_fake_compiler(client, script, help)
	if !os.exists(path_in(client.directory, workspace.CONFIG_NAME, context.temp_allocator)) {
		write_file(client.directory, workspace.CONFIG_NAME, `{"odin_root": "odin"}`)
	}
}

replace_fake_compiler :: proc(client: ^Client, script: string, help := NEW_COMPILER_HELP) {
	write_compiler(client, fmt.tprintf("#!/bin/sh\ncd \"$(dirname \"$0\")\"\nif [ \"$1\" = help ]; then\ncat <<'END'\n%s\nEND\nexit\nfi\necho \"$$ $*\" >> started\n%s\n", help, script))
}

write_compiler :: proc(client: ^Client, program: string) {
	path := path_in(client.directory, "odin/odin", context.temp_allocator)
	fresh := path_in(client.directory, "odin/odin.new", context.temp_allocator)
	write_file(client.directory, "odin/odin.new", program)
	_ = os.change_mode(fresh, os.Permissions_All)
	_ = os.rename(fresh, path)
}

compiler_runs :: proc(client: ^Client) -> []string {
	context.allocator = context.temp_allocator
	started := strings.trim_space(read_file(client.directory, "odin/started"))
	return strings.split_lines(started) if started != "" else nil
}

wait_for_compiler_runs :: proc(client: ^Client, count: int, loc := #caller_location) {
	started := time.tick_now()
	for len(compiler_runs(client)) < count {
		if time.tick_since(started) > ANSWER_TIMEOUT {
			report(client.t, loc, "the compiler ran %d times, not %d", len(compiler_runs(client)), count)
			return
		}
		time.sleep(time.Millisecond)
	}
}

compiler_error :: proc(client: ^Client, path, code, message: string) -> string {
	return compiler_errors(client, path, code, message)
}

compiler_errors :: proc(client: ^Client, path, code: string, messages: ..string) -> string {
	context.allocator = context.temp_allocator
	marked, problem := parse_markers(code)
	testing.expect_value(client.t, problem, "")
	testing.expect_value(client.t, len(marked.ranges), len(messages))
	full_path := workspace.canonical_path(path_in(client.directory, path))
	errors := make([]string, len(messages))
	for message, i in messages {
		range := marked.ranges[i]
		line, column := 1, 1
		for character in marked.text[:range.start] {
			column += 1
			if character == '\n' {
				line += 1
				column = 1
			}
		}
		errors[i] = fmt.tprintf(
			"{{\"type\": \"error\", \"pos\": {{\"file\": %q, \"offset\": %d, \"line\": %d, \"column\": %d, \"end_column\": %d}}, \"msgs\": [%q]}}",
			full_path,
			range.start,
			line,
			column,
			column + strings.rune_count(marked.text[range.start:range.end]),
			message,
		)
	}
	return fmt.tprintf("cat <<'END'\n{{\n\"error_count\": %d, \"errors\": [%s]}}\nEND\nexit 1", len(errors), strings.join(errors, ", "))
}
