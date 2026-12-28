#+build !darwin
#+build !linux
package files

Watcher :: struct {}

start_watcher :: proc(store: ^Store, directories: []string, allocator := context.allocator) -> ^Watcher {
	return nil
}

follow :: proc(watcher: ^Watcher, directories: []string) {}

is_watching :: proc(watcher: ^Watcher) -> bool {
	return false
}

stop_watcher :: proc(watcher: ^Watcher) {}
