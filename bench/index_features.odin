package bench

import "../src/features"
import "../src/lsp"
import "../src/server"
import "../src/service"
import "../src/services/indexing"
import "../src/workspace"
import "../tests/testkit"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

SYMBOL_SEARCH :: Benchmark{"workspace symbols through the server", Latency{10 * time.Millisecond, 24, search_symbols}}
IMPORT_ACTIONS :: Benchmark{"edit to import actions", Latency{5 * time.Millisecond, 500, offer_imports}}
PATH_COMPLETION :: Benchmark{"edit to completed path", Latency{10 * time.Millisecond, 500, complete_paths}}
COLLECTION_ACTIONS :: Benchmark{"edit to offered collections", Latency{10 * time.Millisecond, 500, offer_collections}}
UNFITTING_COLLECTIONS :: Benchmark{"edit to one of 5,000 folders", Latency{10 * time.Millisecond, 500, offer_unfitting}}
FITTING_COLLECTIONS :: Benchmark{"edit to one of 1,000 fitting folders", Latency{10 * time.Millisecond, 500, offer_fitting}}
ACTIONS_AMONG_PACKAGES :: Benchmark{"edit to actions among many packages", Latency{10 * time.Millisecond, 500, offer_nothing}}
COROUTINE_FIXES :: Benchmark{"edit to the fix of a coroutine", Latency{10 * time.Millisecond, 500, offer_coroutine_fix}}
APPLIED_COROUTINE_FIX :: Benchmark{"apply the fix of a coroutine", Latency{30 * time.Millisecond, 200, apply_coroutine_fix}}

@(private = "file")
PACKAGE_COUNT :: 5_000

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
big_workspace: ^Indexed_Server

@(private = "file")
BIG_WORKSPACE := Setup {
	build = proc() {
		big_workspace = new(Indexed_Server)
		start_indexed_server(big_workspace, write_big_workspace)
	},
	tear_down = proc() {
		stop_indexed_server(big_workspace)
		free(big_workspace)
	},
}

@(private = "file")
indexed_server :: proc() -> ^Indexed_Server {
	use_setup(&BIG_WORKSPACE)
	return big_workspace
}

@(private = "file")
close_document :: proc(indexed: ^Indexed_Server, uri: string) {
	server.post(indexed.server, lsp.encode_notification("textDocument/didClose", lsp.Text_Document_Params{{uri}}, context.temp_allocator))
}

@(private = "file")
write_big_workspace :: proc(directory: string) {
	write_folders(directory)
	library, _ := testkit.parse_project(testkit.COROUTINE_LIBRARY)
	for file in library {
		testkit.write_file(directory, strings.concatenate({"coroutines/", file.path}), file.source.text)
	}
	testkit.write_file(directory, "coroutines/bench.odin", code_with_coroutines())
}

@(private = "file")
start_indexed_server :: proc(indexed: ^Indexed_Server, prepare: proc(directory: string)) {
	directory, _ := os.make_directory_temp("", "ravenls-bench-*", context.allocator)
	indexed.directory = workspace.canonical_path(directory)
	prepare(indexed.directory)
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
	indexed.server = server.start({features.ALL, services[:], clamp(os.get_processor_core_count(), 2, 16), {indexed, take_answer}, simulated_machine()})
	capabilities: lsp.Client_Capabilities
	capabilities.workspace.execute_command = lsp.Dynamic_Registration{}
	capabilities.text_document.code_action.data_support = true
	capabilities.text_document.code_action.resolve_support.properties = {"edit"}
	ask(indexed, "initialize", lsp.Initialize_Params{root_uri = indexed.uri, capabilities = capabilities})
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
	indexed := indexed_server()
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
	indexed := indexed_server()
	uri := strings.concatenate({indexed.uri, "/bench.odin"})
	defer close_document(indexed, uri)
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
	indexed := indexed_server()
	uri := strings.concatenate({indexed.uri, "/bench.odin"})
	defer close_document(indexed, uri)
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

@(private = "file")
write_folders :: proc(directory: string) {
	for i in 0 ..< PACKAGE_COUNT {
		name := fmt.tprintf("modules/group_%d/module_%d/src/%s/module.odin", i / 50, i, "api" if i % 5 == 0 else "impl")
		if i % 250 == 0 {
			name = fmt.tprintf("modules/group_%d/kit/sound_%d/sound.odin", i / 50, i)
		}
		testkit.write_file(directory, name, "package module\n\nrun :: proc() {}\n")
		free_all(context.temp_allocator)
	}
	testkit.write_file(directory, "libs/kit/ui/ui.odin", "package ui\n")
}

offer_collections :: proc(recorder: ^Recorder) {
	offer_at(recorder, "kit:ui", "libs/kit", true)
}

offer_unfitting :: proc(recorder: ^Recorder) {
	offer_at(recorder, "src:nothing", "modules/group_0/module_1/src", true)
}

offer_fitting :: proc(recorder: ^Recorder) {
	offer_at(recorder, "src:api", "modules/group_0/module_10/src", true)
}

offer_nothing :: proc(recorder: ^Recorder) {
	offer_at(recorder, "kit:ui", "libs/kit", false)
}

@(private = "file")
offer_at :: proc(recorder: ^Recorder, path, folder: string, is_on_import: bool) {
	indexed := indexed_server()
	uri := strings.concatenate({indexed.uri, "/bench.odin"})
	defer close_document(indexed, uri)
	code := fmt.aprintf("%s\nimport \"%s\"\n", real_code(), path)
	server.post(indexed.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 0, code}}))
	last_line := u32(strings.count(code, "\n"))
	on_import := lsp.Position{last_line - 1, 8}
	params := lsp.Code_Action_Params {
		text_document = {uri},
		range         = {on_import, on_import},
	}
	params.ctx.only = {lsp.QUICK_FIX}
	expected := fmt.aprintf(`Add collection \"%s\": \"%s\"`, path[:strings.index_byte(path, ':')], folder)
	for attempt := 0; !strings.contains(indexed.answer, folder); attempt += 1 {
		assert(attempt < 2_000, "the collection is never offered")
		time.sleep(5 * time.Millisecond)
		ask(indexed, "textDocument/codeAction", params)
	}
	if !is_on_import {
		params.range = {{last_line, 8}, {last_line, 8}}
	}
	previous := 0
	for version := 1; next_sample(recorder); version += 1 {
		line := "x := json.unmarshal" if version % 2 == 0 else "xy := json.unmarshal"
		change := lsp.Content_Change{lsp.Range{{last_line, 0}, {last_line, u32(previous)}}, line}
		previous = len(line)
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{uri, version}, {change}}, context.temp_allocator)
		begin(recorder)
		server.post(indexed.server, edit)
		ask(indexed, "textDocument/codeAction", params)
		end(recorder)
		recorder.is_failed ||= strings.contains(indexed.answer, expected) != is_on_import
		free_all(context.temp_allocator)
	}
}

offer_coroutine_fix :: proc(recorder: ^Recorder) {
	fix_a_coroutine(recorder, false)
}

apply_coroutine_fix :: proc(recorder: ^Recorder) {
	fix_a_coroutine(recorder, true)
}

@(private = "file")
fix_a_coroutine :: proc(recorder: ^Recorder, is_applied: bool) {
	indexed := indexed_server()
	uri := strings.concatenate({indexed.uri, "/coroutines/bench.odin"})
	defer close_document(indexed, uri)
	code := code_with_coroutines()
	server.post(indexed.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 0, code}}))
	deferred := u32(strings.count(code[:strings.last_index(code, "defer delete(path)")], "\n"))
	for version := 1; next_sample(recorder); version += 1 {
		context.allocator = context.temp_allocator
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{{deferred + 1, 0}, {deferred + 1, 0 if is_insertion else 1}},
			text  = "\t" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{uri, version}, {change}})
		cursor := lsp.Position{deferred, 2}
		params := lsp.Code_Action_Params {
			text_document = {uri},
			range         = {cursor, cursor},
		}
		if !is_applied {
			begin(recorder)
		}
		server.post(indexed.server, edit)
		ask(indexed, "textDocument/codeAction", params)
		if !is_applied {
			end(recorder)
			recorder.is_failed ||= !strings.contains(indexed.answer, "Allocate 'path'")
			free_all(context.temp_allocator)
			continue
		}
		offered: struct {
			result: []lsp.Code_Action,
		}
		recorder.is_failed ||= !lsp.decode(indexed.answer, &offered)
		for action in offered.result {
			if strings.has_prefix(action.title, "Allocate 'path'") {
				begin(recorder)
				ask(indexed, "codeAction/resolve", action)
				end(recorder)
			}
		}
		recorder.is_failed ||= !strings.contains(indexed.answer, "co.allocator()\"")
		free_all(context.temp_allocator)
	}
}
