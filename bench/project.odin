package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "../src/services/checking"
import "../src/service"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"

SMALL_PROGRAM :: "package game\n\nimport \"core:fmt\"\n\nmain :: proc() {\n\tscore: int = 1\n\tfmt.println(score)\n}\n"

Project :: struct {
	running:   ^server.Server,
	services:  [1]service.Service,
	directory: string,
	uri:       string,
	version:   int,
	mutex:     sync.Mutex,
	published: sync.Cond,
	latest:    Published,
}

Published :: struct {
	version:   int,
	has_error: bool,
}

open_project :: proc(project: ^Project, code: string, odin_root := "") {
	created, error := os.make_directory_temp("", "ravenls-bench-*", context.allocator)
	fmt.assertf(error == nil, "could not create a directory: %v", error)
	project.directory = workspace.canonical_path(created, context.allocator)
	path, _ := os.join_path({project.directory, "main.odin"}, context.allocator)
	_ = os.write_entire_file(path, code)
	if odin_root != "" {
		config, _ := os.join_path({project.directory, workspace.CONFIG_NAME}, context.allocator)
		_ = os.write_entire_file(config, fmt.tprintf(`{{"odin_root": %q}}`, odin_root))
	}
	project.uri = workspace.uri_from_path(path, context.allocator)
	project.latest.version = -1
	project.services = {checking.SERVICE}
	project.running = server.start({features.ALL, project.services[:], 8, {project, watch_diagnostics}, simulated_machine()})
	folders := []lsp.Workspace_Folder{{workspace.uri_from_path(project.directory, context.temp_allocator), "bench"}}
	server.post(project.running, lsp.encode_request(i64(0), "initialize", lsp.Initialize_Params{workspace_folders = folders}, context.temp_allocator))
	server.post(project.running, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{project.uri, "odin", 0, code}}, context.temp_allocator))
}

close_project :: proc(project: ^Project) {
	server.finish(project.running)
	_ = os.remove_all(project.directory)
	delete(project.directory)
	delete(project.uri)
}

encode_edit :: proc(project: ^Project, range: lsp.Range, text: string) -> string {
	project.version += 1
	change := lsp.Content_Change{range, text}
	return lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{project.uri, project.version}, {change}}, context.temp_allocator)
}

wait_for_diagnostics :: proc(project: ^Project, has_error: bool) -> bool {
	started := time.tick_now()
	sync.guard(&project.mutex)
	for project.latest != {project.version, has_error} {
		remaining := 10 * time.Second - time.tick_since(started)
		if remaining <= 0 {
			return false
		}
		sync.wait_with_timeout(&project.published, &project.mutex, remaining)
	}
	return true
}

@(private = "file")
watch_diagnostics :: proc(data: rawptr, body: string) {
	VERSION :: `"version":`
	project := (^Project)(data)
	if !strings.contains(body, "publishDiagnostics") {
		return
	}
	start := strings.index(body, VERSION)
	if start < 0 {
		return
	}
	digits := 0
	version, _ := strconv.parse_int(body[start + len(VERSION):], 10, &digits)
	sync.guard(&project.mutex)
	project.latest = {version, !strings.contains(body, `"diagnostics":[]`)}
	sync.signal(&project.published)
}
