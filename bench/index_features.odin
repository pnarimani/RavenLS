package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "../src/service"
import "../src/services/indexing"
import "../src/workspace"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

SYMBOL_SEARCH :: Benchmark{"workspace symbols through the server", Latency{10 * time.Millisecond, 500, search_symbols}}
IMPORT_ACTIONS :: Benchmark{"edit to import actions", Latency{5 * time.Millisecond, 500, offer_imports}}
PATH_COMPLETION :: Benchmark{"edit to completed path", Latency{10 * time.Millisecond, 500, complete_paths}}

@(private = "file")
Indexed_Server :: struct {
	server:    ^server.Server,
	directory: string,
	uri:       string,
	answered:  sync.Sema,
	answer:    string,
	last_id:   i64,
}

@(private = "file")
start_indexed_server :: proc(indexed: ^Indexed_Server) {
	directory, _ := os.make_directory_temp("", "odinls-bench-*", context.allocator)
	indexed.directory = workspace.canonical_path(directory)
	indexed.uri = workspace.uri_from_path(indexed.directory)
	config, _ := os.join_path({indexed.directory, workspace.CONFIG_NAME}, context.allocator)
	write_error := os.write_entire_file(config, fmt.tprintf(`{{"odin_root": %q}}`, ODIN_ROOT))
	assert(write_error == nil, "could not write the configuration")
	take_answer :: proc(data: rawptr, body: string) {
		if !strings.contains(body[:min(len(body), 64)], `"id"`) {
			return
		}
		indexed := (^Indexed_Server)(data)
		delete(indexed.answer, runtime.heap_allocator())
		indexed.answer = strings.clone(body, runtime.heap_allocator())
		sync.post(&indexed.answered)
	}
	@(static) services: [1]service.Service
	services[0] = indexing.SERVICE
	indexed.server = server.start({features.ALL, services[:], clamp(os.get_processor_core_count(), 2, 16), {indexed, take_answer}})
	ask(indexed, "initialize", lsp.Initialize_Params{root_uri = indexed.uri})
	for !strings.contains(indexed.answer, `"InitWindow"`) {
		time.sleep(5 * time.Millisecond)
		ask(indexed, "workspace/symbol", lsp.Workspace_Symbol_Params{"raylib.InitWindow"})
	}
}

@(private = "file")
stop_indexed_server :: proc(indexed: ^Indexed_Server) {
	server.finish(indexed.server)
	_ = os.remove_all(indexed.directory)
}

@(private = "file")
ask :: proc(indexed: ^Indexed_Server, method: string, params: any) {
	indexed.last_id += 1
	server.post(indexed.server, lsp.encode_request(indexed.last_id, method, params, context.temp_allocator))
	sync.wait(&indexed.answered)
}

search_symbols :: proc(recorder: ^Recorder) {
	indexed := new(Indexed_Server)
	start_indexed_server(indexed)
	defer stop_indexed_server(indexed)
	queries := []string{"e", "s", "init", "to_upper", "read_entire_file", "CreateWindow", "strings.build", "rlvec", "make", "gl_draw", "str", "es"}
	for i := 0; next_sample(recorder); i += 1 {
		begin(recorder)
		ask(indexed, "workspace/symbol", lsp.Workspace_Symbol_Params{queries[i % len(queries)]})
		end(recorder)
		recorder.is_failed ||= !strings.contains(indexed.answer, `"containerName"`)
		free_all(context.temp_allocator)
	}
}

complete_paths :: proc(recorder: ^Recorder) {
	indexed := new(Indexed_Server)
	start_indexed_server(indexed)
	defer stop_indexed_server(indexed)
	uri := strings.concatenate({indexed.uri, "/bench.odin"})
	code := real_code()
	server.post(indexed.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 0, code}}))
	last_line := u32(strings.count(code, "\n"))
	typed := []string{`import "`, `import "core:`, `import "core:enc`, `import "js`, `import "vendor:`, `LOGO :: #load("`}
	previous := 0
	for version := 1; next_sample(recorder); version += 1 {
		line := typed[version % len(typed)]
		change := lsp.Content_Change{lsp.Range{{last_line, 0}, {last_line, u32(previous)}}, line}
		previous = len(line)
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{uri, version}, {change}}, context.temp_allocator)
		params := lsp.Completion_Params {
			text_document = {uri},
			position      = {last_line, u32(len(line))},
		}
		begin(recorder)
		server.post(indexed.server, edit)
		ask(indexed, "textDocument/completion", params)
		end(recorder)
		recorder.is_failed ||= !strings.contains(indexed.answer, `"label"`)
		free_all(context.temp_allocator)
	}
}

offer_imports :: proc(recorder: ^Recorder) {
	indexed := new(Indexed_Server)
	start_indexed_server(indexed)
	defer stop_indexed_server(indexed)
	uri := strings.concatenate({indexed.uri, "/bench.odin"})
	code := strings.concatenate({real_code(), "\nimport \"core:unicode/utf8\"\nimport \"core:bufio\"\n"})
	server.post(indexed.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 0, code}}))
	last_line := u32(strings.count(code, "\n"))
	previous := 0
	for version := 1; next_sample(recorder); version += 1 {
		line := "x := json.unmarshal" if version % 2 == 0 else "xy := json.unmarshal"
		change := lsp.Content_Change{lsp.Range{{last_line, 0}, {last_line, u32(previous)}}, line}
		previous = len(line)
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{uri, version}, {change}}, context.temp_allocator)
		cursor := lsp.Position{last_line, u32(strings.index(line, "json"))}
		begin(recorder)
		server.post(indexed.server, edit)
		ask(indexed, "textDocument/codeAction", lsp.Code_Action_Params{text_document = {uri}, range = {cursor, cursor}})
		end(recorder)
		for title in ([]string{`Import \"core:encoding/json\"`, "Organize imports", "Remove unused imports"}) {
			recorder.is_failed ||= !strings.contains(indexed.answer, title)
		}
		free_all(context.temp_allocator)
	}
}
