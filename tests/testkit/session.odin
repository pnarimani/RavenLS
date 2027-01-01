package testkit

import "../../src/workspace"
import "base:runtime"
import "core:strings"
import "core:os"
import "core:testing"

Target :: union {
	^testing.T,
	^Client,
}

@(private)
Session :: struct {
	client:      ^Client,
	files:       []Project_File,
	main:        ^Project_File,
	is_borrowed: bool,
}

start_server :: proc(t: ^testing.T, source: string, which := RAVENLS, loc := #caller_location) -> ^Client {
	return start_server_with_environment(t, source, nil, which, loc)
}

start_server_with_environment :: proc(t: ^testing.T, source: string, environment: []string, which := RAVENLS, loc := #caller_location) -> ^Client {
	context.allocator = context.temp_allocator
	files := parse_or_report(t, source, loc)
	client := connect_to_binary(t, files, which, environment)
	if initialize(client, default_options(), loc) && len(files) > 0 {
		main := main_file(files)
		open_document(client, main.path, main.source.text)
	}
	return client
}

stop_server :: proc(client: ^Client, loc := #caller_location) {
	t := client.t
	id := send_request(client, "shutdown", nil)
	_, answered := wait_for_answer(client, id)
	notify(client, "exit", nil)
	exit_code := disconnect(client)
	if !answered || exit_code != 0 {
		report(t, loc, "the server did not shut down cleanly: exit code %d", exit_code)
	}
}

start_in_process_server :: proc(t: ^testing.T, files: []Project_File, options: Options, loc := #caller_location, is_open := true) -> ^Client {
	client := connect_in_process(t, files, options)
	if initialize(client, options, loc) && len(files) > 0 && is_open {
		main := main_file(files)
		open_document(client, main.path, main.source.text)
	}
	return client
}

@(private)
begin_indexed_session :: proc(target: Target, files: []Project_File, loc: runtime.Source_Code_Location) -> (session: Session, ok: bool) {
	receiver, needs_server := target.(^testing.T)
	if !needs_server || len(files) == 0 {
		return begin_session(target, files, loc)
	}
	session = {files = files, main = main_file(files)}
	session.client = start_indexed_project(receiver, files, loc = loc)
	return session, true
}

start_server_in :: proc(t: ^testing.T, directory: string, options: Options, loc := #caller_location) -> ^Client {
	indexed := with_index(options)
	client := connect_in_process(t, nil, indexed, directory)
	if initialize(client, indexed, loc) {
		wait_for_index(client, loc)
	}
	return client
}

start_indexed_project :: proc(t: ^testing.T, files: []Project_File, odin_root := "", loc := #caller_location) -> ^Client {
	context.allocator = context.temp_allocator
	options := with_index(default_options())
	options.folder = folder_with_config(files)
	if _, is_configured := find_file(files, workspace.CONFIG_NAME); !is_configured && options.folder == "" {
		options.odin_root = odin_root if odin_root != "" else fixture_root()
	}
	client := start_in_process_server(t, files, options, loc)
	wait_for_index(client, loc)
	return client
}

@(private = "file")
folder_with_config :: proc(files: []Project_File) -> string {
	for file in files {
		if os.base(file.path) == workspace.CONFIG_NAME {
			folder, _, _ := strings.partition(file.path, workspace.CONFIG_NAME)
			return strings.trim_suffix(folder, "/")
		}
	}
	return ""
}

@(private)
begin_session :: proc(target: Target, files: []Project_File, loc: runtime.Source_Code_Location, options := Maybe(Options){}, is_open := true) -> (session: Session, ok: bool) {
	session.files = files
	if len(files) == 0 {
		return
	}
	session.main = main_file(files)
	switch receiver in target {
	case ^testing.T:
		session.client = start_in_process_server(receiver, files, options.? or_else default_options(), loc, is_open)
	case ^Client:
		session.client = receiver
		session.is_borrowed = true
		for file in files {
			if !is_open {
				write_file(receiver.directory, file.path, file.source.text)
				tell_changed_on_disk(receiver, file.path)
			} else if file.path not_in receiver.documents {
				open_document(receiver, file.path, file.source.text)
			} else if code_at(receiver, file.path) != file.source.text {
				report(receiver.t, loc, "the editor holds different code in %s:\n%s", file.path, code_at(receiver, file.path))
				return session, false
			}
		}
	}
	return session, true
}

@(private)
end_session :: proc(session: Session) {
	if session.client != nil && !session.is_borrowed {
		disconnect(session.client)
	}
}

@(private)
tester_of :: proc(target: Target) -> ^testing.T {
	switch receiver in target {
	case ^testing.T:
		return receiver
	case ^Client:
		return receiver.t
	}
	return nil
}

@(private)
parse_or_report :: proc(t: ^testing.T, source: string, loc: runtime.Source_Code_Location, labels := KNOWN_LABELS) -> []Project_File {
	files, problem := parse_project(source, labels)
	if problem != "" {
		report(t, loc, "the test's code is malformed: %s", problem)
		return nil
	}
	return files
}

@(private)
parse_change_or_report :: proc(t: ^testing.T, diff: string, loc: runtime.Source_Code_Location) -> (change: Change, ok: bool) {
	problem: string
	change, problem = parse_diff(diff)
	if problem != "" {
		report(t, loc, "the test's diff is malformed: %s", problem)
	}
	return change, problem == ""
}

@(private)
main_file :: proc(files: []Project_File) -> ^Project_File {
	for &file in files {
		if file.source.cursor != nil {
			return &file
		}
	}
	for &file in files {
		if _, _, has_selection := selection_in(file.source); has_selection {
			return &file
		}
	}
	return &files[0]
}

@(private)
selection_in :: proc(source: Marked_Source) -> (start, end: int, ok: bool) {
	for range in source.ranges {
		if range.label == "sel" {
			return range.start, range.end, true
		}
	}
	return
}

render_project :: proc(files: []Project_File) -> string {
	output := strings.builder_make()
	for file in files {
		if len(files) > 1 || file.path != DEFAULT_PATH {
			strings.write_string(&output, FILE_HEADER)
			strings.write_string(&output, file.path)
			strings.write_byte(&output, '\n')
		}
		strings.write_string(&output, render_markers(file.source))
	}
	return strings.to_string(output)
}
