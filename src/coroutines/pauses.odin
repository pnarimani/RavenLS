package coroutines

import "../sema"
import "../snapshot"
import "../syntax"
import "base:runtime"
import "core:strings"

@(private = "file")
Known_Pause :: struct {
	reach: u64,
	pause: ^Pause,
}

@(private = "file", rodata)
THE_PAUSE := Pause{}

@(private)
pause_in :: proc(analysis: ^Analysis, procedure: Procedure) -> ^Pause {
	if procedure.is_pause {
		return &THE_PAUSE
	}
	if !procedure.has_body || !can_reach(analysis.reach, procedure.directory) {
		return nil
	}
	summary := summary_of(analysis, procedure)
	if summary.is_open {
		analysis.lowest = min(analysis.lowest, summary.lowest)
		return summary.pause
	}
	if summary.is_pause_known {
		return summary.pause
	}
	if pause, is_known := recall_pause(analysis, procedure); is_known {
		summary.pause = pause
		summary.is_pause_known = true
		return pause
	}
	analysis.asked += 1
	summary.procedure = procedure
	summary.order = analysis.asked
	summary.lowest = analysis.asked
	summary.is_open = true
	place := len(analysis.open)
	append(&analysis.open, summary)

	outer := analysis.lowest
	analysis.lowest = summary.order
	if body := body_for(analysis, procedure); body != nil {
		for call in body.calls {
			if pause := pause_of(analysis, body, call); pause != nil {
				summary.pause = pause
				break
			}
		}
	} else {
		analysis.is_uncertain = true
	}
	summary.lowest = analysis.lowest
	analysis.lowest = min(outer, summary.lowest)
	summary.is_pause_known = true

	if summary.lowest == summary.order {
		close_cycle(analysis, place)
	}
	return summary.pause
}

@(private = "file")
close_cycle :: proc(analysis: ^Analysis, place: int) {
	cycle := analysis.open[place:]
	has_pause := false
	for member in cycle {
		has_pause ||= member.pause != nil
	}
	for member in cycle {
		member.is_open = false
		if has_pause && member.pause == nil {
			member.is_pause_known = false
		} else {
			remember_pause(analysis, member.procedure, member.pause)
		}
	}
	resize(&analysis.open, place)
}

@(private = "file")
file_of :: proc(analysis: ^Analysis, procedure: Procedure) -> ^syntax.File {
	file := snapshot.hold_file(analysis.session.files, procedure.path)
	if file == nil || file.id != procedure.file {
		return nil
	}
	return file
}

@(private = "file")
recall_pause :: proc(analysis: ^Analysis, procedure: Procedure) -> (pause: ^Pause, ok: bool) {
	file := file_of(analysis, procedure)
	if file == nil {
		return
	}
	note := sema.recall(analysis.session, file, procedure.start) or_return
	known := (^Known_Pause)(note)
	if known.reach != analysis.reach.fingerprint {
		return
	}
	return known.pause, true
}

@(private = "file")
remember_pause :: proc(analysis: ^Analysis, procedure: Procedure, pause: ^Pause) {
	if analysis.is_uncertain {
		return
	}
	file := file_of(analysis, procedure)
	if file == nil {
		return
	}
	allocator, ok := sema.note_allocator(analysis.session, file)
	if !ok {
		return
	}
	known := new(Known_Pause, allocator)
	known^ = {analysis.reach.fingerprint, copy_pause(pause, allocator)}
	sema.remember(analysis.session, file, procedure.start, known)
}

@(private = "file")
copy_pause :: proc(pause: ^Pause, allocator: runtime.Allocator) -> (first: ^Pause) {
	link := &first
	step := pause
	for _ in 0 ..< MAX_CAUSES + 1 {
		if step == nil {
			break
		}
		copied := new(Pause, allocator)
		copied^ = {
			path   = strings.clone(step.path, allocator),
			start  = step.start,
			end    = step.end,
			inside = strings.clone(step.inside, allocator),
		}
		link^ = copied
		link = &copied.next
		step = step.next
	}
	return
}
