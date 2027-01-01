#+build !darwin
#+build !linux
#+build !windows
package files

Watcher :: struct {}

start_watcher :: proc(store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	return nil
}

follow :: proc(watcher: ^Watcher, directory: string) {}

restart_watcher :: proc(watcher: ^Watcher, store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	stop_watcher(watcher)
	return start_watcher(store, directories, allocator)
}

is_watching :: proc(watcher: ^Watcher) -> bool {
	return false
}

stop_watcher :: proc(watcher: ^Watcher) {}
