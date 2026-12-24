package refresh

import "../../service"
import "../../snapshot"
import "../../syntax"
import "../../threads"
import "../../workspace"
import "core:fmt"
import "core:hash/xxhash"
import "core:odin/ast"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

SERVICE := service.Service {
	name             = "refresh",
	start            = start,
	settings_changed = settings_changed,
	document_changed = document_changed,
	file_changed     = file_changed,
	stop             = stop,
}

@(private = "file")
QUIET_TIME :: 400 * time.Millisecond
@(private = "file")
LONGEST_WAIT :: 3 * time.Second
@(private = "file")
SHORTEST_GAP :: time.Second

@(private)
Refreshing :: struct {
	host:         ^service.Host,
	declarations: map[string]u64,
	has_settings: bool,

	mutex:        sync.Mutex,
	wanted:       sync.Cond,
	is_wanted:    bool,
	is_stopping:  bool,
	first_change: time.Tick,
	last_change:  time.Tick,
	thread:       ^threads.Thread,
}

@(private)
start :: proc(host: ^service.Host) -> rawptr {
	context.allocator = host.allocator
	refreshing := new(Refreshing)
	refreshing.host = host
	refreshing.declarations = make(map[string]u64)
	capabilities := host.client.capabilities.workspace
	if capabilities.inlay_hint.refresh_support || capabilities.semantic_tokens.refresh_support {
		refreshing.thread = threads.start(refreshing, send_refreshes)
	}
	return refreshing
}

@(private)
stop :: proc(data: rawptr) {
	refreshing := (^Refreshing)(data)
	context.allocator = refreshing.host.allocator
	if refreshing.thread != nil {

		{
			sync.guard(&refreshing.mutex)
			refreshing.is_stopping = true
		}
		sync.signal(&refreshing.wanted)
		threads.destroy(refreshing.thread)
	}
	for path in refreshing.declarations {
		delete(path)
	}
	delete(refreshing.declarations)
	free(refreshing)
}

@(private)
settings_changed :: proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
	refreshing := (^Refreshing)(data)
	if refreshing.has_settings {
		want_refresh(refreshing)
	}
	refreshing.has_settings = true
}

@(private)
document_changed :: proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
	refreshing := (^Refreshing)(data)
	if refreshing.thread == nil {
		return
	}
	declared := fingerprint_of_declarations(file)
	previous, is_known := refreshing.declarations[file.path]
	if !is_known {
		refreshing.declarations[strings.clone(file.path, refreshing.host.allocator)] = declared
		return
	}
	if previous == declared {
		return
	}
	refreshing.declarations[file.path] = declared
	if is_another_open(refreshing, service.current_view(owner), file.path) {
		want_refresh(refreshing)
	}
}

@(private)
file_changed :: proc(data: rawptr, owner: ^service.Owner, path: string) {
	refreshing := (^Refreshing)(data)
	view := service.current_view(owner)
	if refreshing.thread == nil || snapshot.find_open_file(view, path) != nil {
		return
	}
	if key, _ := delete_key(&refreshing.declarations, path); key != "" {
		delete(key, refreshing.host.allocator)
	}
	if is_another_open(refreshing, view, path) {
		want_refresh(refreshing)
	}
}

@(private = "file")
is_another_open :: proc(refreshing: ^Refreshing, view: ^snapshot.View, path: string) -> bool {
	for other in refreshing.declarations {
		if other != path && snapshot.find_open_file(view, other) != nil {
			return true
		}
	}
	return false
}

@(private = "file")
fingerprint_of_declarations :: proc(file: ^syntax.File) -> u64 {
	bodies := make([dynamic][2]int, context.temp_allocator)
	visitor := ast.Visitor {
		data = &bodies,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if literal, is_literal := node.derived.(^ast.Proc_Lit); is_literal && literal.body != nil {
				append((^[dynamic][2]int)(visitor.data), [2]int{literal.body.pos.offset, literal.body.end.offset})
				return nil
			}
			return visitor
		},
	}
	for declaration in syntax.tree(file).decls {
		ast.walk(&visitor, declaration)
	}
	slice.sort_by(bodies[:], proc(a, b: [2]int) -> bool {
		return a[0] < b[0]
	})
	state, _ := xxhash.XXH3_create_state(context.temp_allocator)
	written := 0
	for body in bodies {
		if body[0] >= written && body[1] <= len(file.text) {
			xxhash.XXH3_64_update(state, transmute([]u8)file.text[written:body[0]])
			written = body[1]
		}
	}
	xxhash.XXH3_64_update(state, transmute([]u8)file.text[written:])
	return u64(xxhash.XXH3_64_digest(state))
}

@(private = "file")
want_refresh :: proc(refreshing: ^Refreshing) {
	if refreshing.thread == nil {
		return
	}

	{
		sync.guard(&refreshing.mutex)
		refreshing.last_change = time.tick_now()
		if !refreshing.is_wanted {
			refreshing.is_wanted = true
			refreshing.first_change = refreshing.last_change
		}
	}
	sync.signal(&refreshing.wanted)
}

@(private = "file")
send_refreshes :: proc(refreshing: ^Refreshing) {
	context.allocator = refreshing.host.allocator
	threads.set_urgency(.Background)
	sent: time.Tick
	count := 0
	for wait_until_quiet(refreshing, sent) {
		capabilities := refreshing.host.client.capabilities.workspace
		if capabilities.inlay_hint.refresh_support {
			count += 1
			service.request(refreshing.host, fmt.tprintf("odinls/refresh/%d", count), "workspace/inlayHint/refresh")
		}
		if capabilities.semantic_tokens.refresh_support {
			count += 1
			service.request(refreshing.host, fmt.tprintf("odinls/refresh/%d", count), "workspace/semanticTokens/refresh")
		}
		sent = time.tick_now()
		free_all(context.temp_allocator)
	}
}

@(private = "file")
wait_until_quiet :: proc(refreshing: ^Refreshing, sent: time.Tick) -> bool {
	sync.guard(&refreshing.mutex)
	for !refreshing.is_stopping {
		if !refreshing.is_wanted {
			sync.wait(&refreshing.wanted, &refreshing.mutex)
			continue
		}
		quiet := QUIET_TIME - time.tick_since(refreshing.last_change)
		quiet = min(quiet, LONGEST_WAIT - time.tick_since(refreshing.first_change))
		if sent != {} {
			quiet = max(quiet, SHORTEST_GAP - time.tick_since(sent))
		}
		if quiet <= 0 {
			refreshing.is_wanted = false
			return true
		}
		sync.wait_with_timeout(&refreshing.wanted, &refreshing.mutex, quiet)
	}
	return false
}
