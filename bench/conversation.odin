package bench

import "../src/features"
import "../src/lsp"
import "../src/request"
import "../src/server"
import "../tests/testkit"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:time"

Answers :: struct {
	arrived:  sync.Sema,
	wanted:   string,
	shortest: int,
	count:    int,
	keeps:    bool,
	body:     string,
}

Conversation :: struct {
	project: Code_Project,
	running: ^server.Server,
	uri:     string,
	other:   string,
	host:    ^Host,
	is_own:  bool,
	answers: Answers,
}

@(private = "file")
Host :: struct {
	directory:   string,
	running:     ^server.Server,
	mutex:       sync.Mutex,
	listener:    ^Answers,
	initialized: sync.Sema,
	fixtures:    int,
}

@(private = "file")
Host_Key :: struct {
	feature_count: int,
	settings:      string,
	is_low_memory: bool,
}

@(private = "file")
hosts: map[Host_Key]^Host

@(private = "file")
HOSTS := Setup {
	build = proc() {
		hosts = make(map[Host_Key]^Host)
	},
	tear_down = proc() {
		for _, host in hosts {
			close_host(host)
		}
		delete(hosts)
	},
}

begin_conversation :: proc(conversation: ^Conversation, features: []request.Feature, more_imports := "", more_code := "", settings := "", others: []testkit.Project_File = nil, is_low_memory := false, is_own := false) -> bool {
	host, is_ready := host_for(features, settings, is_low_memory, is_own)
	folder := testkit.path_in(host.directory, fmt.aprintf("fixture_%d", host.fixtures))
	host.fixtures += 1
	conversation.project = create_code_project(more_imports, more_code, "", others, folder)
	conversation.uri = strings.concatenate({"file://", testkit.path_in(folder, "main.odin")})
	conversation.host = host
	conversation.is_own = is_own
	conversation.running = host.running
	listen(host, &conversation.answers)
	server.post(host.running, lsp.encode_notification("textDocument/didOpen", lsp.Did_Open_Params{{conversation.uri, "odin", 0, conversation.project.code}}))
	return is_ready
}

end_conversation :: proc(conversation: ^Conversation) {
	listen(conversation.host, nil)
	if conversation.is_own {
		close_host(conversation.host)
		return
	}
	for uri in ([]string{conversation.uri, conversation.other}) {
		if uri != "" {
			server.post(conversation.running, lsp.encode_notification("textDocument/didClose", lsp.Text_Document_Params{{uri}}, context.temp_allocator))
		}
	}
}

wait_for_answer :: proc(conversation: ^Conversation) -> bool {
	return sync.wait_with_timeout(&conversation.answers.arrived, 30 * time.Second)
}

@(private = "file")
host_for :: proc(features: []request.Feature, settings: string, is_low_memory, is_own: bool) -> (host: ^Host, is_ready: bool) {
	context.allocator = runtime.heap_allocator()
	if is_own {
		return open_host(features, settings, is_low_memory)
	}
	use_setup(&HOSTS)
	key := Host_Key{len(features), strings.clone(settings), is_low_memory}
	if key in hosts {
		return hosts[key], true
	}
	host, is_ready = open_host(features, settings, is_low_memory)
	hosts[key] = host
	return
}

@(private = "file")
open_host :: proc(chosen: []request.Feature, settings: string, is_low_memory: bool) -> (host: ^Host, is_ready: bool) {
	host = new(Host)
	host.directory = testkit.create_directory(nil)
	testkit.configure_odin_root(host.directory, ODIN_ROOT, settings)
	reader := low_memory_machine() if is_low_memory else simulated_machine()
	host.running = server.start({chosen if len(chosen) < len(features.ALL) else features.ALL, nil, 8, {host, receive}, reader})
	root := strings.concatenate({"file://", host.directory})
	initialize := lsp.Initialize_Params{root_uri = root}
	initialize.capabilities.text_document.code_action.data_support = true
	initialize.capabilities.text_document.code_action.disabled_support = true
	initialize.capabilities.text_document.code_action.resolve_support.properties = {"edit"}
	initialize.capabilities.text_document.semantic_tokens = {
		requests        = {range = json.Boolean(true), full = json.Boolean(true)},
		token_types     = testkit.ALL_TOKEN_TYPES,
		token_modifiers = testkit.ALL_TOKEN_MODIFIERS,
	}
	server.post(host.running, lsp.encode_request(i64(0), "initialize", initialize))
	is_ready = sync.wait_with_timeout(&host.initialized, 30 * time.Second)
	return
}

@(private = "file")
close_host :: proc(host: ^Host) {
	server.finish(host.running)
	testkit.remove_directory(host.directory)
}

@(private = "file")
listen :: proc(host: ^Host, answers: ^Answers) {
	sync.guard(&host.mutex)
	host.listener = answers
}

@(private = "file")
receive :: proc(data: rawptr, body: string) {
	host := (^Host)(data)
	sync.guard(&host.mutex)
	answers := host.listener
	if answers == nil {
		sync.post(&host.initialized)
		return
	}
	wanted := answers.wanted if answers.wanted != "" else ".odin"
	is_wanted := len(body) >= answers.shortest && strings.contains(body, wanted)
	if is_wanted && answers.keeps {
		delete(answers.body, runtime.heap_allocator())
		answers.body = strings.clone(body, runtime.heap_allocator())
	}
	sync.atomic_add(&answers.count, int(is_wanted))
	sync.post(&answers.arrived)
}
