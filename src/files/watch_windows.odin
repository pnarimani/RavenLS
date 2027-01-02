package files

import "../threads"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:sys/windows"

@(private = "file")
BUFFER_BYTES :: 64 << 10

@(private = "file")
WAKE :: 0
@(private = "file")
STOP :: 1

@(private = "file")
Kind :: enum {
	Folders,
	Files,
}

@(private = "file")
FILTERS := [Kind]windows.DWORD {
	.Folders = windows.FILE_NOTIFY_CHANGE_DIR_NAME,
	.Files   = windows.FILE_NOTIFY_CHANGE_FILE_NAME | windows.FILE_NOTIFY_CHANGE_SIZE | windows.FILE_NOTIFY_CHANGE_LAST_WRITE,
}

@(private = "file")
Watch :: struct {
	overlapped: windows.OVERLAPPED,
	buffer:     [BUFFER_BYTES / size_of(windows.DWORD)]windows.DWORD,
	root:       string,
	kind:       Kind,
	handle:     windows.HANDLE,
	is_dropped: bool,
}

Watcher :: struct {
	store:         ^Store,
	port:          windows.HANDLE,
	thread:        ^threads.Thread,
	mutex:         sync.Mutex,
	was_applied:   sync.Cond,
	roots:         []string,
	missing:       [dynamic]string,
	wanted:        int,
	applied:       int,
	missing_count: int,
	blind_count:   int,
	watches:       [dynamic]^Watch,
	reading:       int,
	allocator:     runtime.Allocator,
}

start_watcher :: proc(store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	trace.zone("files: start watcher")
	watcher := new(Watcher, allocator)
	watcher.store = store
	watcher.allocator = allocator
	watcher.missing = make([dynamic]string, allocator)
	watcher.watches = make([dynamic]^Watch, allocator)
	keep_roots(watcher, directories)
	watcher.wanted = 1
	watcher.port = windows.CreateIoCompletionPort(windows.INVALID_HANDLE_VALUE, nil, 0, 1)
	if watcher.port == nil {
		return watcher
	}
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
	want_again(watcher)
	return watcher
}

follow :: proc(watcher: ^Watcher, directory: string) {
	if watcher == nil || watcher.thread == nil {
		return
	}
	if sync.atomic_load(&watcher.applied) == sync.atomic_load(&watcher.wanted) && sync.atomic_load(&watcher.missing_count) == 0 {
		return
	}
	sync.guard(&watcher.mutex)
	if watcher.applied == watcher.wanted {
		if !is_inside_any(directory, watcher.missing[:]) {
			return
		}
		want_again(watcher)
	}
	for wanted := watcher.wanted; watcher.applied < wanted; {
		sync.cond_wait(&watcher.was_applied, &watcher.mutex)
	}
}

is_watching :: proc(watcher: ^Watcher) -> bool {
	return watcher != nil && watcher.thread != nil && sync.atomic_load(&watcher.blind_count) == 0
}

stop_watcher :: proc(watcher: ^Watcher) {
	if watcher == nil {
		return
	}
	if watcher.thread != nil {
		windows.PostQueuedCompletionStatus(watcher.port, 0, STOP, nil)
		threads.join(watcher.thread)
		threads.destroy(watcher.thread)
	}
	if watcher.port != nil {
		windows.CloseHandle(watcher.port)
	}
	forget_missing(watcher)
	delete(watcher.missing)
	delete(watcher.watches)
	forget_roots(watcher)
	free(watcher, watcher.allocator)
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

@(private = "file")
forget_missing :: proc(watcher: ^Watcher) {
	for root in watcher.missing {
		delete(root, watcher.allocator)
	}
	clear(&watcher.missing)
}

@(private = "file")
want_again :: proc(watcher: ^Watcher) {
	sync.atomic_add(&watcher.wanted, 1)
	windows.PostQueuedCompletionStatus(watcher.port, 0, WAKE, nil)
}

@(private = "file")
is_inside_any :: proc(directory: string, roots: []string) -> bool {
	for root in roots {
		if workspace.is_inside(directory, root) {
			return true
		}
	}
	return false
}

@(private = "file")
receive_events :: proc(watcher: ^Watcher) {
	trace.name_thread("disk watcher")
	for {
		apply_roots(watcher)
		free_all(context.temp_allocator)
		bytes: windows.DWORD
		key: windows.ULONG_PTR
		overlapped: ^windows.OVERLAPPED
		is_complete := windows.GetQueuedCompletionStatus(watcher.port, &bytes, &key, &overlapped, windows.INFINITE)
		if overlapped == nil {
			if !is_complete || key == STOP {
				break
			}
			continue
		}
		receive_completion(watcher, (^Watch)(overlapped), bool(is_complete), int(bytes))
	}
	drop_watches(watcher)
}

@(private = "file")
apply_roots :: proc(watcher: ^Watcher) {
	wanted: int
	roots: []string
	{
		sync.guard(&watcher.mutex)
		if watcher.applied == watcher.wanted {
			return
		}
		wanted = watcher.wanted
		roots = make([]string, len(watcher.roots), context.temp_allocator)
		for root, i in watcher.roots {
			roots[i] = strings.clone(root, context.temp_allocator)
		}
	}
	for i := len(watcher.watches) - 1; i >= 0; i -= 1 {
		if !slice.contains(roots, watcher.watches[i].root) {
			drop_watch(watcher, i)
		}
	}
	missing := make([dynamic]string, context.temp_allocator)
	blind := 0
	for root in roots {
		is_there, is_refused := true, false
		for kind in Kind {
			if !has_watch(watcher, root, kind) {
				error := add_watch(watcher, root, kind)
				is_there &&= error == windows.ERROR_SUCCESS
				is_refused ||= error != windows.ERROR_SUCCESS && error != windows.ERROR_FILE_NOT_FOUND && error != windows.ERROR_PATH_NOT_FOUND
			}
		}
		if !is_there {
			append(&missing, root)
		}
		if is_refused {
			blind += 1
		}
	}
	sync.guard(&watcher.mutex)
	forget_missing(watcher)
	for root in missing {
		append(&watcher.missing, strings.clone(root, watcher.allocator))
	}
	sync.atomic_store(&watcher.missing_count, len(watcher.missing))
	sync.atomic_store(&watcher.blind_count, blind)
	sync.atomic_store(&watcher.applied, wanted)
	sync.cond_broadcast(&watcher.was_applied)
}

@(private = "file")
has_watch :: proc(watcher: ^Watcher, root: string, kind: Kind) -> bool {
	for watch in watcher.watches {
		if watch.kind == kind && watch.root == root {
			return true
		}
	}
	return false
}

@(private = "file")
add_watch :: proc(watcher: ^Watcher, root: string, kind: Kind) -> (error: windows.DWORD) {
	handle := workspace.open_folder_for_changes(root)
	if handle == windows.INVALID_HANDLE_VALUE {
		return windows.GetLastError()
	}
	watch := new(Watch, watcher.allocator)
	watch.root = strings.clone(root, watcher.allocator)
	watch.kind = kind
	watch.handle = handle
	if windows.CreateIoCompletionPort(handle, watcher.port, 0, 0) == nil || !read_next(watcher, watch) {
		error = windows.GetLastError()
		windows.CloseHandle(handle)
		free_watch(watcher, watch)
		return
	}
	append(&watcher.watches, watch)
	return windows.ERROR_SUCCESS
}

@(private = "file")
read_next :: proc(watcher: ^Watcher, watch: ^Watch) -> bool {
	watch.overlapped = {}
	if !windows.ReadDirectoryChangesW(watch.handle, &watch.buffer, size_of(watch.buffer), true, FILTERS[watch.kind], nil, &watch.overlapped, nil) {
		return false
	}
	watcher.reading += 1
	return true
}

@(private = "file")
free_watch :: proc(watcher: ^Watcher, watch: ^Watch) {
	delete(watch.root, watcher.allocator)
	free(watch, watcher.allocator)
}

@(private = "file")
drop_watch :: proc(watcher: ^Watcher, index: int) {
	watch := watcher.watches[index]
	unordered_remove(&watcher.watches, index)
	watch.is_dropped = true
	windows.CancelIoEx(watch.handle, &watch.overlapped)
	windows.CloseHandle(watch.handle)
}

@(private = "file")
drop_watches :: proc(watcher: ^Watcher) {
	for len(watcher.watches) > 0 {
		drop_watch(watcher, len(watcher.watches) - 1)
	}
	for watcher.reading > 0 {
		bytes: windows.DWORD
		key: windows.ULONG_PTR
		overlapped: ^windows.OVERLAPPED
		is_complete := windows.GetQueuedCompletionStatus(watcher.port, &bytes, &key, &overlapped, windows.INFINITE)
		if overlapped != nil {
			receive_completion(watcher, (^Watch)(overlapped), bool(is_complete), int(bytes))
		} else if !is_complete {
			return
		}
	}
}

@(private = "file")
receive_completion :: proc(watcher: ^Watcher, watch: ^Watch, is_complete: bool, bytes: int) {
	watcher.reading -= 1
	if watch.is_dropped {
		free_watch(watcher, watch)
		return
	}
	if is_complete {
		if bytes > 0 {
			report_entries(watcher, watch)
		} else {
			report(watcher.store, watch.root, was_lost = true)
		}
		if read_next(watcher, watch) {
			return
		}
	}
	lose_watch(watcher, watch)
}

@(private = "file")
lose_watch :: proc(watcher: ^Watcher, watch: ^Watch) {
	root := strings.clone(watch.root, context.temp_allocator)
	if index, is_found := slice.linear_search(watcher.watches[:], watch); is_found {
		unordered_remove(&watcher.watches, index)
	}
	windows.CloseHandle(watch.handle)
	free_watch(watcher, watch)
	{
		sync.guard(&watcher.mutex)
		if !slice.contains(watcher.missing[:], root) {
			append(&watcher.missing, strings.clone(root, watcher.allocator))
			sync.atomic_store(&watcher.missing_count, len(watcher.missing))
		}
	}
	report(watcher.store, root, was_lost = true)
}

@(private = "file")
report_entries :: proc(watcher: ^Watcher, watch: ^Watch) {
	bytes := ([^]byte)(&watch.buffer)
	offset := 0
	for {
		entry := (^windows.FILE_NOTIFY_INFORMATION)(&bytes[offset])
		units := ([^]u16)(&entry.FileName)[:entry.FileNameLength / size_of(u16)]
		name, error := windows.utf16_to_utf8(units, context.temp_allocator)
		if error == nil && (watch.kind == .Folders || is_watched_name(name[workspace.last_separator(name) + 1:])) {
			separator := "" if strings.has_suffix(watch.root, `\`) else `\`
			path := strings.concatenate({watch.root, separator, name}, context.temp_allocator)
			if !is_hidden_below({watch.root}, path) {
				report(watcher.store, path)
			}
		}
		if entry.NextEntryOffset == 0 {
			return
		}
		offset += int(entry.NextEntryOffset)
	}
}
