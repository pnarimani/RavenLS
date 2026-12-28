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
	parts:      Parts,
}

@(private)
Part :: enum u8 {
	Inactive_Code,
	Coroutines,
}

@(private)
Parts :: bit_set[Part;u8]

@(private)
Wanted :: struct {
	view:      ^snapshot.View,
	due:       time.Tick,
	sequence:  int,
	was_typed: bool,
	is_new:    bool,
	parts:     Parts,
}

@(private)
grey_open_files :: proc(checking: ^Checking, view: ^snapshot.View) {
	want_open_files(checking, view, time.tick_now(), understood_parts(checking))
}

@(private)
follow_coroutines :: proc(checking: ^Checking, view: ^snapshot.View) {
	if view.settings.warns_about_coroutines {
		want_open_files(checking, view, time.tick_add(time.tick_now(), GREYING_PAUSE), {.Coroutines})
	}
}

@(private = "file")
want_open_files :: proc(checking: ^Checking, view: ^snapshot.View, due: time.Tick, parts: Parts) {
	sync.guard(&checking.mutex)
	for file in view.open_files {
		if !is_odin_code(file.path) {
			continue
		}
		is_needed, is_new := note_analysed(checking, view, file, parts)
		if is_needed {
			checking.greying.sequence += 1
			want(checking, file.path, {snapshot.retain(view), due, checking.greying.sequence, false, is_new, parts})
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
note_analysed :: proc(checking: ^Checking, view: ^snapshot.View, file: ^syntax.File, parts: Parts) -> (is_needed, is_new: bool) {
	greying := &checking.greying
	previous, is_known := greying.analysed[file.path]
	analysed := Analysed{file.id, greying.generation, view.root.disk_revision, parts}
	if is_known && previous.file == analysed.file && previous.generation == analysed.generation && previous.disk == analysed.disk {
		if parts <= previous.parts {
			return false, false
		}
		analysed.parts += previous.parts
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
	sync.guard(&checking.mutex)
	checking.greying.sequence += 1
	want(checking, path, {snapshot.retain(view), time.tick_add(time.tick_now(), GREYING_PAUSE), checking.greying.sequence, true, false, understood_parts(checking)})
	sync.signal(&checking.greying.arrived)
}

@(private = "file")
understood_parts :: proc(checking: ^Checking) -> Parts {
	understood := checking.host.client.capabilities.text_document.publish_diagnostics.tag_support.value_set
	return {.Inactive_Code, .Coroutines} if slice.contains(understood, lsp.Diagnostic_Tag.Unnecessary) else {.Coroutines}
}

@(private = "file")
is_urgent :: proc(wanted: Wanted) -> bool {
	return !wanted.was_typed && wanted.parts != {.Coroutines}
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
	if (is_urgent(wanted) || is_urgent(previous)) && time.tick_diff(previous.due, wanted.due) > 0 {
		merged.due = previous.due
	}
	merged.was_typed ||= previous.was_typed
	merged.is_new ||= previous.is_new
	merged.parts += previous.parts
	checking.greying.wanted[path] = merged
}

@(private)
run_greying :: proc(checking: ^Checking) {
	context.allocator = checking.host.allocator
	threads.set_urgency(.Requested)
	trace.name_thread("greyer")
	for {
		path, wanted := next_to_grey(checking) or_break
		view := wanted.view
		if .Inactive_Code in wanted.parts {
			grey_file(checking, wanted, path)
		}
		if .Coroutines in wanted.parts {
			check_coroutines(checking, view, path)
		}
		snapshot.release(view)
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
check_coroutines :: proc(checking: ^Checking, view: ^snapshot.View, path: string) {
	trace.zone("checking: check coroutines", path)
	result := begin_result(checking)
	found: service.Coroutine_Problems
	if view.settings.warns_about_coroutines {
		found = service.coroutine_problems(checking.host, view, path, &checking.stop, allocator_of(result))
	} else if file := snapshot.find_open_file(view, path); file != nil {
		found.file = file.id
	}
	post_event(checking, {kind = .Followed, path = strings.clone(path, allocator_of(result)), result = result, coroutines = found})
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
			want(checking, file.path, {snapshot.retain(edited.view), time.tick_now(), edited.sequence, false, false, {.Inactive_Code}})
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
