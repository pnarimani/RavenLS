package bench

import "../src/index"
import "../src/lsp"
import "../src/request"
import "../src/server"
import "../src/service"
import "../src/services/indexing"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

INDEX_READY :: Benchmark{"index of all collections after a cold start", Latency{200 * time.Millisecond, 20, start_with_an_index}}
FUZZY_SEARCH :: Benchmark{"fuzzy search over every symbol", Latency{10 * time.Millisecond, 500, search_everything}}
EXPORTED_NAMES :: Benchmark{"exported names by name and prefix", Latency{1 * time.Millisecond, 2_000, look_up_exported_names}}
RECEIVERS :: Benchmark{"procedures by first parameter", Latency{10 * time.Millisecond, 500, find_fake_methods}}
INDEX_UPDATE :: Benchmark{"index update after an edit", Latency{5 * time.Millisecond, 1_000, update_index}}
LARGE_CHANGE :: Benchmark{"index update after 4,000 files changed", Latency{300 * time.Millisecond, 20, update_after_a_large_change}}
INDEX_MEMORY :: Benchmark{"memory of the server with a full index", Memory{LOW_MEMORY, hold_an_index}}

MIN_INDEXED_SYMBOLS :: 50_000

@(private = "file")
Session :: struct {
	server:    ^server.Server,
	answered:  sync.Sema,
	published: sync.Sema,
	latest:    ^index.Snapshot,
	directory: string,
	uri:       string,
}

@(private = "file")
session: Session

@(private = "file")
keep_index :: proc(ctx: ^request.Context, params: struct {}) -> bool {
	if ctx.view.index == nil || !ctx.view.index.is_complete {
		return false
	}
	if session.latest != nil {
		index.release(session.latest)
	}
	session.latest = index.retain(ctx.view.index)
	return true
}

@(private = "file")
METHODS := []request.Method{request.method("bench/keepIndex", keep_index)}

@(private = "file")
answer: [64]byte

@(private = "file")
is_index_ready :: proc() -> bool {
	server.post(session.server, lsp.encode_request(i64(7), "bench/keepIndex", struct {}{}, context.temp_allocator))
	sync.wait(&session.answered)
	return strings.contains(string(answer[:]), "true")
}

@(private = "file")
start_session :: proc() {
	directory, _ := os.make_directory_temp("", "ravenls-bench-*", context.allocator)
	session.directory = workspace.canonical_path(directory)
	session.uri = workspace.uri_from_path(session.directory)
	config, _ := os.join_path({session.directory, workspace.CONFIG_NAME}, context.allocator)
	write_error := os.write_entire_file(config, fmt.tprintf(`{{"odin_root": %q}}`, ODIN_ROOT))
	assert(write_error == nil, "could not write the configuration")
	features := make([]request.Feature, 1)
	features[0].methods = METHODS
	services := make([]service.Service, 1)
	services[0] = indexing.SERVICE
	respond :: proc(data: rawptr, body: string) {
		if !strings.contains(body, `"id"`) {
			return
		}
		answer = {}
		copy(answer[:], body)
		sync.post(&session.answered)
	}
	session.server = server.start({features, services, clamp(os.get_processor_core_count(), 2, 16), {nil, respond}, simulated_machine()})
	server.post(session.server, lsp.encode_request(i64(0), "initialize", lsp.Initialize_Params{root_uri = session.uri}))
	sync.wait(&session.answered)
}

@(private = "file")
stop_session :: proc() {
	if session.latest != nil {
		index.release(session.latest)
	}
	server.finish(session.server)
	_ = os.remove_all(session.directory)
	session = {}
}

@(private = "file")
wait_until_ready :: proc() {
	for !is_index_ready() {
		time.sleep(200 * time.Microsecond)
	}
}

start_with_an_index :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT
	for next_sample(recorder) {
		begin(recorder)
		start_session()
		wait_until_ready()
		end(recorder)
		recorder.is_failed ||= len(index.search(session.latest, {text = "e"}, allocator = context.temp_allocator)) < MIN_INDEXED_SYMBOLS / 4
		stop_session()
		free_all(context.temp_allocator)
	}
}

search_everything :: proc(recorder: ^Recorder) {
	start_session()
	defer stop_session()
	wait_until_ready()
	queries := []string{"e", "s", "init", "to_upper", "read_entire_file", "CreateWindow", "strings.build", "rlvec", "a", "make", "xyzzy", "set_title", "gl_draw", "str", "ss", "es", "er", "sse", "aaa"}
	for i := 0; next_sample(recorder); i += 1 {
		begin(recorder)
		found := index.search(session.latest, {text = queries[i % len(queries)], limit = 200}, allocator = context.temp_allocator)
		end(recorder)
		recorder.is_failed ||= len(found) == 0 && queries[i % len(queries)] != "xyzzy"
		free_all(context.temp_allocator)
	}
}

look_up_exported_names :: proc(recorder: ^Recorder) {
	start_session()
	defer stop_session()
	wait_until_ready()
	queries := []index.Name_Query {
		{name = "to_upper"},
		{name = "println"},
		{name = "to_", is_prefix = true, limit = 200},
		{name = "s", is_prefix = true, limit = 200},
		{name = "Create", is_prefix = true, limit = 200},
	}
	for i := 0; next_sample(recorder); i += 1 {
		begin(recorder)
		found := index.exported(session.latest, queries[i % len(queries)], context.temp_allocator)
		end(recorder)
		recorder.is_failed ||= len(found) == 0
		free_all(context.temp_allocator)
	}
}

find_fake_methods :: proc(recorder: ^Recorder) {
	start_session()
	defer stop_session()
	wait_until_ready()
	builder := fmt.aprintf(`"%s".Builder`, workspace.canonical_path(strings.concatenate({ODIN_ROOT, "/core/strings"})))
	queries := []index.Receiver_Query{{type = builder}, {type = "string"}, {type = "[]int"}, {type = "[3]f32"}, {type = "map[string]int"}, {type = "u32", name_prefix = "to"}}
	for i := 0; next_sample(recorder); i += 1 {
		begin(recorder)
		found := index.procedures_accepting(session.latest, queries[i % len(queries)], allocator = context.temp_allocator)
		end(recorder)
		recorder.is_failed ||= len(found) == 0
		free_all(context.temp_allocator)
	}
}

update_index :: proc(recorder: ^Recorder) {
	start_session()
	defer stop_session()
	code := real_code()
	uri := strings.concatenate({session.uri, "/parser.odin"})
	server.post(session.server, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 0, code}}))
	wait_until_ready()
	wait_for_name("Parser")
	line := u32(strings.count(code, "\n"))
	for version := 1; next_sample(recorder); version += 1 {
		name := fmt.tprintf("typed_%d", version)
		declaration := fmt.tprintf("%s :: %d\n", name, version)
		end_of_line := u32(0 if version == 1 else len(fmt.tprintf("typed_%d :: %d", version - 1, version - 1)))
		range := lsp.Range{{line, 0}, {line, end_of_line}}
		change := lsp.Content_Change{range, declaration[:len(declaration) - 1]}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{uri, version}, {change}}, context.temp_allocator)
		begin(recorder)
		server.post(session.server, edit)
		wait_for_name(name)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
wait_for_name :: proc(name: string) {
	for {
		_ = is_index_ready()
		if session.latest != nil && len(index.exported(session.latest, {name = name}, context.temp_allocator)) > 0 {
			return
		}
		time.sleep(50 * time.Microsecond)
	}
}

update_after_a_large_change :: proc(recorder: ^Recorder) {
	start_session()
	defer stop_session()
	wait_until_ready()
	recorder.skipped = WARMUP_COUNT
	for round := 1; next_sample(recorder); round += 1 {
		events := make([]lsp.File_Event, 4_000, context.temp_allocator)
		for &event, i in events {
			directory := fmt.tprintf("%s/pkg_%d", session.directory, i % 100)
			_ = os.make_directory(directory)
			path := fmt.tprintf("%s/file_%d.odin", directory, i)
			error := os.write_entire_file(path, fmt.tprintf("package pkg\n\nchanged_%d_%d :: proc(count: int) -> int {{\n\treturn count + %d\n}}\n", round, i, i))
			recorder.is_failed ||= error != nil
			event = {workspace.uri_from_path(path, context.temp_allocator), .Changed}
		}
		change := lsp.encode_notification("workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events}, context.temp_allocator)
		begin(recorder)
		server.post(session.server, change)
		wait_for_name(fmt.tprintf("changed_%d_3999", round))
		end(recorder)
		free_all(context.temp_allocator)
	}
}

hold_an_index :: proc() {
	start_session()
	wait_until_ready()
}
