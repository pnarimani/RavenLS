package files

import "../trace"
import "../workspace"
import "base:runtime"
import "core:strings"

foreign import core_services "system:CoreServices.framework"
foreign import system "system:System"

@(private = "file")
Stream :: distinct rawptr
@(private = "file")
Queue :: distinct rawptr

@(private = "file")
Stream_Context :: struct {
	version:          int,
	info:             rawptr,
	retain:           rawptr,
	release:          rawptr,
	copy_description: rawptr,
}

@(private = "file")
Callback :: #type proc "c" (stream: Stream, info: rawptr, count: uint, paths: [^]cstring, flags: [^]u32, ids: [^]u64)

@(default_calling_convention = "c")
foreign core_services {
	@(private = "file")
	CFStringCreateWithCString :: proc(allocator: rawptr, text: cstring, encoding: u32) -> rawptr ---
	@(private = "file")
	CFArrayCreate :: proc(allocator: rawptr, values: [^]rawptr, count: int, callbacks: rawptr) -> rawptr ---
	@(private = "file")
	CFRelease :: proc(object: rawptr) ---
	@(private = "file")
	FSEventStreamCreate :: proc(allocator: rawptr, callback: Callback, context_: ^Stream_Context, paths: rawptr, since: u64, latency: f64, flags: u32) -> Stream ---
	@(private = "file")
	FSEventStreamSetDispatchQueue :: proc(stream: Stream, queue: Queue) ---
	@(private = "file")
	FSEventStreamStart :: proc(stream: Stream) -> b8 ---
	@(private = "file")
	FSEventStreamStop :: proc(stream: Stream) ---
	@(private = "file")
	FSEventStreamInvalidate :: proc(stream: Stream) ---
	@(private = "file")
	FSEventStreamRelease :: proc(stream: Stream) ---
}

@(default_calling_convention = "c")
foreign system {
	@(private = "file")
	dispatch_queue_create :: proc(label: cstring, attributes: rawptr) -> Queue ---
	@(private = "file")
	dispatch_release :: proc(object: Queue) ---
	@(private = "file")
	dispatch_sync_f :: proc(queue: Queue, data: rawptr, work: proc "c" (data: rawptr)) ---
}

@(private = "file")
UTF8 :: 0x08000100
@(private = "file")
SINCE_NOW :: max(u64)
@(private = "file")
LATENCY :: 0.05
@(private = "file")
NO_DEFER :: 0x02
@(private = "file")
FILE_EVENTS :: 0x10

@(private = "file")
MUST_SCAN :: 0x1
@(private = "file")
CREATED :: 0x100
@(private = "file")
REMOVED :: 0x200
@(private = "file")
RENAMED :: 0x800
@(private = "file")
IS_DIRECTORY :: 0x20000

Watcher :: struct {
	store:     ^Store,
	roots:     []string,
	stream:    Stream,
	queue:     Queue,
	allocator: runtime.Allocator,
}

start_watcher :: proc(store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	trace.zone("files: start watcher")
	watcher := new(Watcher, allocator)
	watcher.store = store
	watcher.allocator = allocator
	roots := outermost(directories, context.temp_allocator)
	watcher.roots = make([]string, len(roots), allocator)
	names := make([]rawptr, len(roots), context.temp_allocator)
	for root, i in roots {
		watcher.roots[i] = strings.clone(root, allocator)
		names[i] = CFStringCreateWithCString(nil, strings.clone_to_cstring(root, context.temp_allocator), UTF8)
	}
	paths := CFArrayCreate(nil, raw_data(names), len(names), nil)
	defer {
		CFRelease(paths)
		for name in names {
			CFRelease(name)
		}
	}
	settings := Stream_Context{info = watcher}
	watcher.stream = FSEventStreamCreate(nil, receive_events, &settings, paths, SINCE_NOW, LATENCY, NO_DEFER | FILE_EVENTS)
	if watcher.stream == nil {
		return watcher
	}
	watcher.queue = dispatch_queue_create("ravenls.files", nil)
	FSEventStreamSetDispatchQueue(watcher.stream, watcher.queue)
	FSEventStreamStart(watcher.stream)
	return watcher
}

follow :: proc(watcher: ^Watcher, directory: string) {}

restart_watcher :: proc(watcher: ^Watcher, store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	stop_watcher(watcher)
	return start_watcher(store, directories, allocator)
}

is_watching :: proc(watcher: ^Watcher) -> bool {
	return watcher != nil && watcher.queue != nil
}

stop_watcher :: proc(watcher: ^Watcher) {
	if watcher == nil {
		return
	}
	if watcher.stream != nil {
		FSEventStreamStop(watcher.stream)
		FSEventStreamInvalidate(watcher.stream)
		FSEventStreamRelease(watcher.stream)
	}
	if watcher.queue != nil {
		dispatch_sync_f(watcher.queue, nil, proc "c" (data: rawptr) {})
		dispatch_release(watcher.queue)
	}
	for root in watcher.roots {
		delete(root, watcher.allocator)
	}
	delete(watcher.roots, watcher.allocator)
	free(watcher, watcher.allocator)
}

@(private = "file")
receive_events :: proc "c" (stream: Stream, info: rawptr, count: uint, paths: [^]cstring, flags: [^]u32, ids: [^]u64) {
	context = runtime.default_context()
	watcher := (^Watcher)(info)
	for i in 0 ..< count {
		path := string(paths[i])
		flag := flags[i]
		is_directory := flag & IS_DIRECTORY != 0
		was_lost := flag & MUST_SCAN != 0
		is_wanted := was_lost
		if is_directory {
			is_wanted ||= flag & (CREATED | REMOVED | RENAMED) != 0
		} else {
			is_wanted ||= is_watched_name(path[workspace.last_separator(path) + 1:])
		}
		if is_wanted && !is_hidden_below(watcher.roots, path) {
			report(watcher.store, path, was_lost = was_lost)
		}
	}
	free_all(context.temp_allocator)
}
