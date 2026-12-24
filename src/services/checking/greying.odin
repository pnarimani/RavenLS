package checking

import "../../lsp"
import "../../service"
import "../../snapshot"
import "../../threads"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

@(private)
Greying :: struct {
	wanted:  map[string]^snapshot.View,
	arrived: sync.Cond,
}

@(private)
grey_open_files :: proc(checking: ^Checking, view: ^snapshot.View, directory := "") {
	understood := checking.host.client.capabilities.text_document.publish_diagnostics.tag_support.value_set
	if !slice.contains(understood, lsp.Diagnostic_Tag.Unnecessary) {
		return
	}
	sync.guard(&checking.mutex)
	for path in checking.open_files {
		if directory != "" && os.dir(path) != directory {
			continue
		}
		if previous, is_wanted := checking.greying.wanted[path]; is_wanted {
			snapshot.release(previous)
			checking.greying.wanted[path] = snapshot.retain(view)
		} else {
			checking.greying.wanted[strings.clone(path, checking.host.allocator)] = snapshot.retain(view)
		}
	}
	sync.signal(&checking.greying.arrived)
}

@(private)
run_greying :: proc(checking: ^Checking) {
	context.allocator = checking.host.allocator
	threads.set_urgency(.Requested)
	for {
		path, view := next_to_grey(checking) or_break
		result := begin_result(checking)
		inactive: service.Inactive_Code
		if view.settings.greys_inactive {
			inactive = service.inactive_code(checking.host, view, path, &checking.stop, allocator_of(result))
		}
		if file := snapshot.find_open_file(view, path); file != nil && !view.settings.greys_inactive {
			inactive.file = file.id
		}
		message := fmt.aprintf("not compiled for %s", view.settings.target.name, allocator = allocator_of(result))
		post_event(checking, {kind = .Greyed, path = strings.clone(path, allocator_of(result)), result = result, inactive = inactive, message = message})
		snapshot.release(view)
		delete(path)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
next_to_grey :: proc(checking: ^Checking) -> (path: string, view: ^snapshot.View, ok: bool) {
	sync.guard(&checking.mutex)
	for len(checking.greying.wanted) == 0 {
		if checking.is_stopping {
			return
		}
		sync.wait(&checking.greying.arrived, &checking.mutex)
	}
	if checking.is_stopping {
		return
	}
	for candidate, wanted in checking.greying.wanted {
		path, view = candidate, wanted
		break
	}
	delete_key(&checking.greying.wanted, path)
	return path, view, true
}

@(private)
destroy_greying :: proc(greying: ^Greying) {
	for path, view in greying.wanted {
		snapshot.release(view)
		delete(path)
	}
	delete(greying.wanted)
}
