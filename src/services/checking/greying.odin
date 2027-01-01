package checking

import "../../compiler"
import "../../files"
import "../../lsp"
import "../../service"
import "../../snapshot"
import "../../syntax"
import "../../threads"
import "../../trace"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

@(private = "file")
GREYING_PAUSE :: 300 * time.Millisecond

@(private)
Greying :: struct {
	wanted:     map[string]Wanted,
	arrived:    sync.Cond,
	constants:  map[string]u64,
	analysed:   map[string]Analysed,
	sequence:   int,
	generation: int,
}

@(private)
Analysed :: struct {
	file:       syntax.File_Id,
	generation: int,
	disk:       files.Revision,
}

@(private)
Wanted :: struct {
	view:      ^snapshot.View,
	due:       time.Tick,
	sequence:  int,
	was_typed: bool,
	is_new:    bool,
}

@(private)
grey_open_files :: proc(checking: ^Checking, view: ^snapshot.View) {
	if !can_show_grey(checking) {
		return
	}
	sync.guard(&checking.mutex)
	for file in view.open_files {
		if !is_odin_code(file.path) {
			continue
		}
		is_needed, is_new := note_analysed(checking, view, file)
		if is_needed {
			checking.greying.sequence += 1
			want(checking, file.path, {snapshot.retain(view), time.tick_now(), checking.greying.sequence, false, is_new})
		}
	}
	sync.signal(&checking.greying.arrived)
}

@(private)
outdate_analyses :: proc(checking: ^Checking) {
	sync.guard(&checking.mutex)
	checking.greying.generation += 1
}

@(private = "file")
note_analysed :: proc(checking: ^Checking, view: ^snapshot.View, file: ^syntax.File) -> (is_needed, is_new: bool) {
	greying := &checking.greying
	previous, is_known := greying.analysed[file.path]
	analysed := Analysed{file.id, greying.generation, view.root.disk_revision}
	if is_known && previous == analysed {
		return false, false
	}
	if is_known {
		greying.analysed[file.path] = analysed
	} else {
		greying.analysed[strings.clone(file.path, checking.host.allocator)] = analysed
	}
	return true, !is_known
}

@(private)
grey_typed_file :: proc(checking: ^Checking, view: ^snapshot.View, path: string) {
	if !can_show_grey(checking) {
		return
	}
	sync.guard(&checking.mutex)
	checking.greying.sequence += 1
	want(checking, path, {snapshot.retain(view), time.tick_add(time.tick_now(), GREYING_PAUSE), checking.greying.sequence, true, false})
	sync.signal(&checking.greying.arrived)
}

@(private = "file")
can_show_grey :: proc(checking: ^Checking) -> bool {
	understood := checking.host.client.capabilities.text_document.publish_diagnostics.tag_support.value_set
	return slice.contains(understood, lsp.Diagnostic_Tag.Unnecessary)
}

@(private = "file")
want :: proc(checking: ^Checking, path: string, wanted: Wanted) {
	previous, is_wanted := checking.greying.wanted[path]
	if !is_wanted {
		checking.greying.wanted[strings.clone(path, checking.host.allocator)] = wanted
		return
	}
	merged := wanted
	if previous.sequence > wanted.sequence {
		merged.view, merged.sequence = previous.view, previous.sequence
		snapshot.release(wanted.view)
	} else {
		snapshot.release(previous.view)
	}
	if (!wanted.was_typed || !previous.was_typed) && time.tick_diff(previous.due, wanted.due) > 0 {
		merged.due = previous.due
	}
	merged.was_typed ||= previous.was_typed
	merged.is_new ||= previous.is_new
	checking.greying.wanted[path] = merged
}

@(private)
run_greying :: proc(checking: ^Checking) {
	context.allocator = checking.host.allocator
	threads.set_urgency(.Requested)
	trace.name_thread("greyer")
	for {
		path, wanted := next_to_grey(checking) or_break
		grey_file(checking, wanted, path)
		snapshot.release(wanted.view)
		delete(path)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
grey_file :: proc(checking: ^Checking, wanted: Wanted, path: string) {
	trace.zone("checking: grey file", path)
	view := wanted.view
	file := snapshot.find_open_file(view, path)
	has_new_constants := file != nil && have_constants_changed(checking, file) && wanted.was_typed
	if has_new_constants || file != nil && wanted.is_new && !compiler.is_saved(view, file) {
		grey_other_files(checking, wanted, path)
	}
	result := begin_result(checking)
	inactive: service.Inactive_Code
	if view.settings.greys_inactive {
		inactive = service.inactive_code(checking.host, view, path, &checking.stop, allocator_of(result))
	} else if file != nil {
		inactive.file = file.id
	}
	message := fmt.aprintf("not compiled for %s", view.settings.target.name, allocator = allocator_of(result))
	if view.settings.project_count > 1 {
		message = strings.clone("no profile compiles this", allocator_of(result))
	}
	post_event(checking, {kind = .Greyed, path = strings.clone(path, allocator_of(result)), result = result, inactive = inactive, message = message})
}

@(private = "file")
have_constants_changed :: proc(checking: ^Checking, file: ^syntax.File) -> bool {
	constants := syntax.fingerprint_of(file, .Constants)
	sync.guard(&checking.mutex)
	previous, is_known := checking.greying.constants[file.path]
	if !is_known {
		checking.greying.constants[strings.clone(file.path, checking.host.allocator)] = constants
		return true
	}
	checking.greying.constants[file.path] = constants
	return previous != constants
}

@(private)
forget_constants :: proc(checking: ^Checking, path: string) {
	sync.guard(&checking.mutex)
	key, _ := delete_key(&checking.greying.constants, path)
	delete(key, checking.host.allocator)
	analysed, _ := delete_key(&checking.greying.analysed, path)
	delete(analysed, checking.host.allocator)
}

@(private = "file")
grey_other_files :: proc(checking: ^Checking, edited: Wanted, path: string) {
	sync.guard(&checking.mutex)
	for file in edited.view.open_files {
		if file.path != path && is_odin_code(file.path) {
			want(checking, file.path, {snapshot.retain(edited.view), time.tick_now(), edited.sequence, false, false})
		}
	}
}

@(private = "file")
next_to_grey :: proc(checking: ^Checking) -> (path: string, wanted: Wanted, ok: bool) {
	sync.guard(&checking.mutex)
	for !checking.is_stopping {
		if len(checking.greying.wanted) == 0 {
			trace.zone("idle")
			sync.wait(&checking.greying.arrived, &checking.mutex)
			continue
		}
		for candidate, entry in checking.greying.wanted {
			if path == "" || time.tick_diff(entry.due, wanted.due) > 0 {
				path, wanted = candidate, entry
			}
		}
		if remaining := time.tick_diff(time.tick_now(), wanted.due); remaining > 0 {
			path = ""
			trace.zone("checking: pause before greying")
			sync.wait_with_timeout(&checking.greying.arrived, &checking.mutex, remaining)
			continue
		}
		delete_key(&checking.greying.wanted, path)
		return path, wanted, true
	}
	return
}

@(private)
destroy_greying :: proc(greying: ^Greying) {
	for path, wanted in greying.wanted {
		snapshot.release(wanted.view)
		delete(path)
	}
	delete(greying.wanted)
	for path in greying.constants {
		delete(path)
	}
	delete(greying.constants)
	for path in greying.analysed {
		delete(path)
	}
	delete(greying.analysed)
}
