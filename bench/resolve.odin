package bench

import "base:runtime"
import "../src/features/definition"
import "../src/lsp"
import "../src/request"
import "../src/sema"
import "../src/server"
import "../src/snapshot"
import "../src/syntax"
import "../src/threads"
import "../src/workspace"
import "../tests/testkit"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:time"

SYMBOL_UNDER_CURSOR :: Benchmark{"resolve the symbol under the cursor", Latency{2 * time.Millisecond, 2_000, resolve_under_cursor}}
MEMBERS_OF_A_TYPE :: Benchmark{"list the members of a type", Latency{2 * time.Millisecond, 2_000, list_members}}
FIRST_SYMBOL :: Benchmark{"resolve a symbol with nothing cached", Latency{15 * time.Millisecond, 50, resolve_from_nothing}}
EVERY_NAME :: Benchmark{"resolve every name of 5,000 lines", Latency{60 * time.Millisecond, 100, resolve_every_name}}
NEWEST_SYNTAX_NAMES :: Benchmark{"resolve every name of the newest syntax", Latency{60 * time.Millisecond, 100, resolve_the_newest_syntax}}
INACTIVE_CODE :: Benchmark{"find the inactive code of 5,000 lines", Latency{10 * time.Millisecond, 500, find_inactive_code}}
DEFINITION_AFTER_EDIT :: Benchmark{"edit to definition through the server", Latency{5 * time.Millisecond, 500, edit_to_definition}}
RESOLVE_BASE_AND_CORE :: Benchmark{"memory to resolve base and core in turn", Memory{LOW_MEMORY, visit_base_and_core}}
SEARCH_BASE_AND_CORE :: Benchmark{"memory of one request that reads base and core", Memory{LOW_MEMORY, search_base_and_core}}
FIRST_DEFINITION :: Benchmark{"first definition after a file was opened", Latency{5 * time.Millisecond, 10, define_first}}
ANSWER_DEFINITIONS :: Benchmark{"memory of a server that finds definitions", Memory{LOW_MEMORY, answer_definitions}}
LARGE_IMPORTS :: "\nimport rl \"vendor:raylib\"\nimport \"vendor:sdl3\"\nimport \"core:os\"\nimport \"core:net\"\n"

LARGE_USES :: `
use_large_packages :: proc(camera: rl.Camera3D, event: sdl3.Event, file: ^os.File) {
	position := camera.position
	key := event.key
	socket: net.TCP_Socket
	rl.DrawCube(camera.position, 1, 2, 3, rl.RED)
}
`

CONDITIONAL_CODE :: `
FAST :: #config(FAST, false)

when ODIN_OS == .Windows {
	windows_only :: proc() {}
}

conditional :: proc(amount: int) {
	LIMIT :: 8
	when FAST {
		fast := amount
	} else when size_of(int) == 8 {
		wide := amount + LIMIT
	}
	when ODIN_ARCH == .arm64 {
		arm := amount
	}
}
`

CURSOR_BEFORE :: "DrawCube(camera"

@(private = "file")
NEWEST_SYNTAX :: `
LIMITS_%[0]d :: Entity{{tag = 4}}

newest_%[0]d :: proc() {{
	values: [LIMITS_%[0]d.tag * 2]f32
	#unroll(2, tail = .Loop) for &value, i, lane in values {{
		value = f32(i + lane + LIMITS_%[0]d.id)
	}}
	read: proc(v: type_of(values)) -> [size_of(values)]u8
	entity := Entity{{id = 1, name = "a", tag = len(values)}}
	_, _ = read, entity
}}
`

@(private = "file")
Project :: struct {
	directory: string,
	code:      string,
	resolver:  ^testkit.Resolver,
}

@(private = "file")
create_project :: proc(more_imports := "", more_code := "", settings := "", others: []testkit.Project_File = nil) -> (project: Project) {
	code := real_code()
	first_import := strings.index(code, "\nimport ")
	project.code = strings.concatenate({code[:first_import], LARGE_IMPORTS, more_imports, code[first_import:], LARGE_USES, more_code})
	project.directory = testkit.create_directory(nil)
	testkit.configure_odin_root(project.directory, ODIN_ROOT, settings)
	testkit.write_file(project.directory, "main.odin", project.code)
	for other in others {
		testkit.write_file(project.directory, other.path, other.source.text)
	}
	return
}

@(private = "file")
open_project :: proc() -> Project {
	project := create_project()
	project.resolver = open_limited_resolver(project.directory)
	return project
}

@(private = "file")
close_project :: proc(project: Project) {
	testkit.close_resolver(project.resolver)
	testkit.remove_directory(project.directory)
}

@(private = "file")
main_file :: proc(project: Project) -> ^syntax.File {
	return snapshot.hold_file(&project.resolver.files, testkit.path_in(project.resolver.directory, "main.odin"))
}

@(private = "file")
restart :: proc(resolver: ^testkit.Resolver) {
	testkit.end_resolving(resolver)
	testkit.begin_resolving(resolver)
}

resolve_under_cursor :: proc(recorder: ^Recorder) {
	project := open_project()
	defer close_project(project)
	resolver := project.resolver
	names := sema.names_in(&resolver.session, main_file(project))
	fmt.assertf(len(names) > 10_000, "only %d names were found", len(names))
	for i := 0; next_sample(recorder); i += 1 {
		name := names[i * 7919 % len(names)]
		begin(recorder)
		restart(resolver)
		symbol := sema.symbol_at(&resolver.session, main_file(project), name.start)
		end(recorder)
		recorder.is_failed ||= name.symbol != nil && symbol == nil
		free_all(context.temp_allocator)
	}
}

list_members :: proc(recorder: ^Recorder) {
	project := open_project()
	defer close_project(project)
	resolver := project.resolver
	subjects := []string{"camera.position", "event.key", "file: ^os.File"}
	names := [3]int{len("camera"), len("event"), len("file")}
	for i := 0; next_sample(recorder); i += 1 {
		subject := subjects[i % len(subjects)]
		start := strings.last_index(project.code, subject)
		begin(recorder)
		restart(resolver)
		type := sema.type_between(&resolver.session, main_file(project), start, start + names[i % len(subjects)])
		members := sema.members_of(&resolver.session, type, context.temp_allocator)
		end(recorder)
		recorder.is_failed ||= len(members) < 2
		free_all(context.temp_allocator)
	}
}

resolve_from_nothing :: proc(recorder: ^Recorder) {
	project := create_project()
	defer testkit.remove_directory(project.directory)
	cursor := strings.last_index(project.code, CURSOR_BEFORE)
	for next_sample(recorder) {
		begin(recorder)
		project.resolver = open_limited_resolver(project.directory)
		symbol := sema.symbol_at(&project.resolver.session, main_file(project), cursor)
		end(recorder)
		recorder.is_failed ||= symbol == nil || symbol.name != "DrawCube"
		testkit.close_resolver(project.resolver)
		free_all(context.temp_allocator)
	}
}

resolve_every_name :: proc(recorder: ^Recorder) {
	project := create_project()
	defer testkit.remove_directory(project.directory)
	for next_sample(recorder) {
		project.resolver = open_limited_resolver(project.directory)
		begin(recorder)
		names := sema.names_in(&project.resolver.session, main_file(project), context.temp_allocator)
		end(recorder)
		recorder.is_failed ||= len(names) < 10_000
		testkit.close_resolver(project.resolver)
		free_all(context.temp_allocator)
	}
}

resolve_the_newest_syntax :: proc(recorder: ^Recorder) {
	code := strings.builder_make()
	strings.write_string(&code, "\nBase :: struct { id: int, name: string }\nEntity :: struct { using base: Base, tag: int }\n")
	for i in 0 ..< 250 {
		fmt.sbprintf(&code, NEWEST_SYNTAX, i)
	}
	project := create_project(more_code = strings.to_string(code))
	defer testkit.remove_directory(project.directory)
	for next_sample(recorder) {
		project.resolver = open_limited_resolver(project.directory)
		begin(recorder)
		names := sema.names_in(&project.resolver.session, main_file(project), context.temp_allocator)
		end(recorder)
		recorder.is_failed ||= len(names) < 10_000
		testkit.close_resolver(project.resolver)
		free_all(context.temp_allocator)
	}
}

find_inactive_code :: proc(recorder: ^Recorder) {
	project := create_project(more_code = CONDITIONAL_CODE)
	project.resolver = open_limited_resolver(project.directory)
	defer close_project(project)
	for next_sample(recorder) {
		begin(recorder)
		restart(project.resolver)
		spans, _ := sema.inactive_code(&project.resolver.session, main_file(project), context.temp_allocator)
		end(recorder)
		recorder.is_failed ||= len(spans) < 2
		free_all(context.temp_allocator)
	}
}

Answers :: struct {
	arrived:  sync.Sema,
	wanted:   string,
	shortest: int,
	count:    int,
	keeps:    bool,
	body:     string,
}

Conversation :: struct {
	project: Project,
	running: ^server.Server,
	uri:     string,
	answers: Answers,
}

begin_conversation :: proc(conversation: ^Conversation, features: []request.Feature, more_imports := "", more_code := "", settings := "", others: []testkit.Project_File = nil) -> bool {
	receive :: proc(data: rawptr, body: string) {
		answers := (^Answers)(data)
		wanted := answers.wanted if answers.wanted != "" else ".odin"
		is_wanted := len(body) >= answers.shortest && strings.contains(body, wanted)
		if is_wanted && answers.keeps {
			delete(answers.body, runtime.heap_allocator())
			answers.body = strings.clone(body, runtime.heap_allocator())
		}
		sync.atomic_add(&answers.count, int(is_wanted))
		sync.post(&answers.arrived)
	}
	project := create_project(more_imports, more_code, settings, others)
	conversation.project = project
	conversation.uri = strings.concatenate({"file://", testkit.path_in(project.directory, "main.odin")})
	conversation.running = server.start({features, nil, 8, {&conversation.answers, receive}, simulated_machine()})
	root := strings.concatenate({"file://", project.directory})
	initialize := lsp.Initialize_Params{root_uri = root}
	initialize.capabilities.text_document.code_action.data_support = true
	initialize.capabilities.text_document.code_action.disabled_support = true
	initialize.capabilities.text_document.code_action.resolve_support.properties = {"edit"}
	initialize.capabilities.text_document.semantic_tokens = {
		requests        = {range = json.Boolean(true), full = json.Boolean(true)},
		token_types     = testkit.ALL_TOKEN_TYPES,
		token_modifiers = testkit.ALL_TOKEN_MODIFIERS,
	}
	server.post(conversation.running, lsp.encode_request(i64(0), "initialize", initialize))
	is_answered := wait_for_answer(conversation)
	server.post(conversation.running, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{conversation.uri, "odin", 0, project.code}}))
	return is_answered
}

end_conversation :: proc(conversation: ^Conversation) {
	server.finish(conversation.running)
	testkit.remove_directory(conversation.project.directory)
}

wait_for_answer :: proc(conversation: ^Conversation) -> bool {
	return sync.wait_with_timeout(&conversation.answers.arrived, 30 * time.Second)
}

position_of :: proc(code: string, offset: int) -> lsp.Position {
	before := code[:offset]
	return {u32(strings.count(before, "\n")), u32(len(before) - strings.last_index(before, "\n") - 1)}
}

@(private = "file")
ask_for_definition :: proc(conversation: ^Conversation, id: int, position: lsp.Position) {
	params := lsp.Text_Document_Position_Params{{conversation.uri}, position}
	server.post(conversation.running, lsp.encode_request(i64(id), "textDocument/definition", params, context.temp_allocator))
}

define_first :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT
	for next_sample(recorder) {
		conversation := new(Conversation)
		recorder.is_failed ||= !begin_conversation(conversation, {definition.FEATURE})
		cursor := position_of(conversation.project.code, strings.last_index(conversation.project.code, CURSOR_BEFORE))
		cursor.character += 1
		time.sleep(200 * time.Millisecond)
		begin(recorder)
		ask_for_definition(conversation, 1, cursor)
		recorder.is_failed ||= !wait_for_answer(conversation)
		end(recorder)
		end_conversation(conversation)
	}
}

edit_to_definition :: proc(recorder: ^Recorder) {
	conversation: Conversation
	recorder.is_failed ||= !begin_conversation(&conversation, {definition.FEATURE})
	defer end_conversation(&conversation)
	cursor := position_of(conversation.project.code, strings.last_index(conversation.project.code, CURSOR_BEFORE))
	cursor.character += 1
	for version := 1; next_sample(recorder); version += 1 {
		is_insertion := version % 2 == 1
		change := lsp.Content_Change {
			range = lsp.Range{{cursor.line - 1, 0}, {cursor.line - 1, 0 if is_insertion else 1}},
			text  = "\t" if is_insertion else "",
		}
		edit := lsp.encode_notification("textDocument/didChange", lsp.Did_Change_Params{{conversation.uri, version}, {change}}, context.temp_allocator)
		found := conversation.answers.count
		begin(recorder)
		server.post(conversation.running, edit)
		ask_for_definition(&conversation, version, cursor)
		recorder.is_failed ||= !wait_for_answer(&conversation)
		end(recorder)
		recorder.is_failed ||= conversation.answers.count == found
		free_all(context.temp_allocator)
	}
}

answer_definitions :: proc() {
	QUESTION_COUNT :: 4_000
	QUESTIONS_AT_ONCE :: 16
	conversation: Conversation
	assert(begin_conversation(&conversation, {definition.FEATURE}))
	defer end_conversation(&conversation)
	code := conversation.project.code
	offset := 0
	for asked := 0; asked < QUESTION_COUNT; asked += QUESTIONS_AT_ONCE {
		for i in 0 ..< QUESTIONS_AT_ONCE {
			offset = (offset + 7919) % len(code)
			ask_for_definition(&conversation, asked + i + 1, position_of(code, offset))
		}
		for _ in 0 ..< QUESTIONS_AT_ONCE {
			assert(wait_for_answer(&conversation))
		}
		free_all(context.temp_allocator)
	}
	fmt.assertf(conversation.answers.count > QUESTION_COUNT / 4, "only %d definitions were found", conversation.answers.count)
}

resolve_in_a_large_cache :: proc(recorder: ^Recorder) {
	project := open_project()
	defer close_project(project)
	resolver := project.resolver
	resolve_libraries(resolver, restart)
	names := sema.names_in(&resolver.session, main_file(project))
	for i := 0; next_sample(recorder); i += 1 {
		name := names[i * 7919 % len(names)]
		begin(recorder)
		restart(resolver)
		symbol := sema.symbol_at(&resolver.session, main_file(project), name.start)
		end(recorder)
		recorder.is_failed ||= name.symbol != nil && symbol == nil
		free_all(context.temp_allocator)
	}
}

@(private = "file")
Waiting :: struct {
	sources: ^workspace.Sources,
	is_over: bool,
	longest: time.Duration,
}

@(private = "file")
ask_for_changes :: proc(waiting: ^Waiting) {
	threads.set_urgency(.Interactive)
	for !sync.atomic_load(&waiting.is_over) {
		started := time.tick_now()
		_ = workspace.changes_in(waiting.sources, "")
		waiting.longest = max(waiting.longest, time.tick_since(started))
		time.sleep(20 * time.Microsecond)
	}
}

wait_while_memory_is_given_back :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT
	for next_sample(recorder) {
		project := open_project()
		resolver := project.resolver
		resolve_libraries(resolver, restart)
		testkit.end_resolving(resolver)
		before := workspace.loaded_memory(&resolver.sources)
		sema.forget_programs(&resolver.cache)
		waiting := Waiting {
			sources = &resolver.sources,
		}
		thread := threads.start(&waiting, ask_for_changes)
		workspace.limit_sources(&resolver.sources, 0)
		workspace.trim_sources(&resolver.sources)
		sync.atomic_store(&waiting.is_over, true)
		threads.destroy(thread)
		record(recorder, waiting.longest)
		recorder.is_failed ||= workspace.loaded_memory(&resolver.sources) >= before
		testkit.begin_resolving(resolver)
		close_project(project)
		free_all(context.temp_allocator)
	}
}

give_back_memory :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT
	for next_sample(recorder) {
		project := open_project()
		resolver := project.resolver
		resolve_libraries(resolver, restart)
		testkit.end_resolving(resolver)
		before := sema.idle_memory(&resolver.cache)
		simulated.pressure = .Low
		begin(recorder)
		limit_resolver(resolver)
		sema.trim_cache(&resolver.cache)
		workspace.trim_sources(&resolver.sources)
		end(recorder)
		simulated.pressure = .Plenty
		recorder.is_failed ||= sema.idle_memory(&resolver.cache) >= before
		testkit.begin_resolving(resolver)
		close_project(project)
		free_all(context.temp_allocator)
	}
}

visit_base_and_core :: proc() {
	resolve_base_and_core(restart)
}

search_base_and_core :: proc() {
	resolve_base_and_core(proc(resolver: ^testkit.Resolver) {
		sema.trim(&resolver.session)
	})
}

@(private = "file")
resolve_base_and_core :: proc(after_each_file: proc(resolver: ^testkit.Resolver)) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	resolver := open_limited_resolver(directory)
	defer testkit.close_resolver(resolver)
	resolve_libraries(resolver, after_each_file)
}

@(private = "file")
resolve_libraries :: proc(resolver: ^testkit.Resolver, after_each_file: proc(resolver: ^testkit.Resolver)) {
	names := 0
	for collection in ([]string{"base", "core"}) {
		root := strings.concatenate({ODIN_ROOT, "/", collection})
		for found in workspace.list_packages(root) {
			for path in workspace.list_package_files(found.directory, workspace.host_target()) {
				names += len(sema.names_in(&resolver.session, snapshot.hold_file(&resolver.files, path), context.temp_allocator))
				after_each_file(resolver)
				free_all(context.temp_allocator)
			}
		}
	}
	fmt.assertf(names > 1_000_000, "only %d names were resolved", names)
}
