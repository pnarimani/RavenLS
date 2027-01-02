package files

import "../threads"
import "../trace"
import "base:runtime"
import "core:strings"
import "core:sync"
import "core:sys/linux"

@(private = "file")
EVENTS :: linux.Inotify_Event_Mask{.CLOSE_WRITE, .MOVED_FROM, .MOVED_TO, .CREATE, .DELETE, .ONLYDIR, .EXCL_UNLINK}

Watcher :: struct {
	store:     ^Store,
	roots:     []string,
	inotify:   linux.Fd,
	stop:      [2]linux.Fd,
	mutex:     sync.Mutex,
	watched:   map[linux.Wd]string,
	known:     map[string]linux.Wd,
	is_full:   bool,
	thread:    ^threads.Thread,
	allocator: runtime.Allocator,
}

start_watcher :: proc(store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	trace.zone("files: start watcher")
	watcher := new(Watcher, allocator)
	watcher.store = store
	watcher.allocator = allocator
	keep_roots(watcher, directories)
	watcher.watched = make(map[linux.Wd]string, allocator)
	watcher.known = make(map[string]linux.Wd, allocator)
	inotify, error := linux.inotify_init1({.CLOEXEC, .NONBLOCK})
	if error != .NONE || linux.pipe2(&watcher.stop, {}) != .NONE {
		return watcher
	}
	watcher.inotify = inotify
	watcher.thread = threads.start(watcher, receive_events)
	return watcher
}

restart_watcher :: proc(watcher: ^Watcher, store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	if watcher == nil {
		return start_watcher(store, directories, allocator)
	}
	sync.guard(&watcher.mutex)
	forget_roots(watcher)
	keep_roots(watcher, directories)
	return watcher
}

@(private = "file")
keep_roots :: proc(watcher: ^Watcher, directories: []string) {
	roots := outermost(directories, context.temp_allocator)
	watcher.roots = make([]string, len(roots), watcher.allocator)
	for root, i in roots {
		watcher.roots[i] = strings.clone(root, watcher.allocator)
	}
}

@(private = "file")
forget_roots :: proc(watcher: ^Watcher) {
	for root in watcher.roots {
		delete(root, watcher.allocator)
	}
	delete(watcher.roots, watcher.allocator)
}

@(private)
follow :: proc(watcher: ^Watcher, directory: string) {
	if watcher == nil || watcher.thread == nil {
		return
	}
	sync.guard(&watcher.mutex)
	path := strings.clone_to_cstring(directory, context.temp_allocator)
	wd, error := linux.inotify_add_watch(watcher.inotify, path, EVENTS)
	if error != .NONE {
		if error == .ENOSPC {
			sync.atomic_store(&watcher.is_full, true)
		}
		return
	}
	old, is_watched := watcher.watched[wd]
	if is_watched && old == directory {
		return
	}
	if is_watched {
		forget_watch(watcher, wd)
	}
	if previous, is_known := watcher.known[directory]; is_known {
		forget_watch(watcher, previous)
	}
	kept := strings.clone(directory, watcher.allocator)
	watcher.watched[wd] = kept
	watcher.known[kept] = wd
}

@(private = "file")
forget_watch :: proc(watcher: ^Watcher, wd: linux.Wd) {
	directory, is_watched := watcher.watched[wd]
	if !is_watched {
		return
	}
	delete_key(&watcher.watched, wd)
	delete_key(&watcher.known, directory)
	delete(directory, watcher.allocator)
}

is_watching :: proc(watcher: ^Watcher) -> bool {
	return watcher != nil && watcher.thread != nil && !sync.atomic_load(&watcher.is_full)
}

stop_watcher :: proc(watcher: ^Watcher) {
	if watcher == nil {
		return
	}
	if watcher.thread != nil {
		stopping := [1]u8{}
		linux.write(watcher.stop[1], stopping[:])
		threads.join(watcher.thread)
		threads.destroy(watcher.thread)
		linux.close(watcher.inotify)
		linux.close(watcher.stop[0])
		linux.close(watcher.stop[1])
	}
	for _, directory in watcher.watched {
		delete(directory, watcher.allocator)
	}
	delete(watcher.watched)
	delete(watcher.known)
	forget_roots(watcher)
	free(watcher, watcher.allocator)
}

@(private = "file")
receive_events :: proc(watcher: ^Watcher) {
	trace.name_thread("disk watcher")
	buffer: [16 << 10]u8
	for {
		ready := [2]linux.Poll_Fd{{fd = watcher.inotify, events = {.IN}}, {fd = watcher.stop[0], events = {.IN}}}
		_, error := linux.poll(ready[:], -1)
		if error != .NONE && error != .EINTR || .IN in ready[1].revents {
			return
		}
		count, _ := linux.read(watcher.inotify, buffer[:])
		for offset := 0; offset + size_of(linux.Inotify_Event) <= count; {
			event := (^linux.Inotify_Event)(&buffer[offset])
			receive_event(watcher, event)
			offset += size_of(linux.Inotify_Event) + int(event.len)
		}
		free_all(context.temp_allocator)
	}
}

@(private = "file")
receive_event :: proc(watcher: ^Watcher, event: ^linux.Inotify_Event) {
	if .Q_OVERFLOW in event.mask {
		sync.guard(&watcher.mutex)
		for root in watcher.roots {
			report(watcher.store, root, was_lost = true)
		}
		return
	}
	directory: string
	{
		sync.guard(&watcher.mutex)
		known, is_known := watcher.watched[event.wd]
		if !is_known {
			return
		}
		if .IGNORED in event.mask {
			forget_watch(watcher, event.wd)
			return
		}
		directory = strings.clone(known, context.temp_allocator)
	}
	if event.len == 0 {
		return
	}
	name := string(cstring(raw_data(&event.name)))
	if !(.ISDIR in event.mask) && !is_watched_name(name) {
		return
	}
	path := strings.concatenate({directory, "/", name}, context.temp_allocator)
	sync.guard(&watcher.mutex)
	if !is_hidden_below(watcher.roots, path) {
		report(watcher.store, path)
	}
}
