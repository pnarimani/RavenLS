package check

import "../lsp"
import "../syntax"
import "../text"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:unicode/utf8"

@(private)
Location :: struct {
	path:         string,
	line, column: int,
}

@(private)
Found :: struct {
	start, end: Location,
	severity:   lsp.Diagnostic_Severity,
	message:    string,
	related:    []Found_Place,
}

@(private)
Found_Place :: struct {
	at:      Location,
	message: string,
}

@(private)
location_in :: proc(file: ^syntax.File, offset: int) -> Location {
	end := clamp(offset, 0, len(file.text))
	line := text.line_at(file.lines, end)
	return {file.path, line + 1, utf8.rune_count_in_string(file.text[file.lines[line]:end]) + 1}
}

@(private)
add_finding :: proc(job: ^Job, list: ^[dynamic]Found, found: Found) {
	sync.guard(&job.mutex)
	context.allocator = job.allocator
	for known in list {
		if known.start == found.start && known.severity == found.severity && known.message == found.message {
			return
		}
	}
	added := found
	added.start.path = strings.clone(found.start.path)
	added.end.path = added.start.path
	added.message = strings.clone(found.message)
	added.related = slice.clone(found.related)
	for &place in added.related {
		place.at.path = strings.clone(place.at.path)
		place.message = strings.clone(place.message)
	}
	append(list, added)
}

@(private)
add_hidden :: proc(job: ^Job, path: string, start: int, message: string) {
	sync.guard(&job.mutex)
	job.hidden[fmt.aprintf("%s:%d:%s", path, start, message, allocator = job.allocator)] = true
}

@(private)
add_note :: proc(job: ^Job, list: ^[dynamic]string, note: string) {
	sync.guard(&job.mutex)
	if !slice.contains(list[:], note) {
		append(list, strings.clone(note, job.allocator))
	}
}

@(private)
findings_of :: proc(job: ^Job) -> []Finding {
	context.allocator = job.allocator
	slice.sort_by(job.found[:], proc(a, b: Found) -> bool {
		switch {
		case a.start.path != b.start.path:
			return a.start.path < b.start.path
		case a.start.line != b.start.line:
			return a.start.line < b.start.line
		case a.start.column != b.start.column:
			return a.start.column < b.start.column
		case a.severity != b.severity:
			return a.severity < b.severity
		}
		return a.message < b.message
	})
	findings := make([]Finding, len(job.found))
	for found, i in job.found {
		related := make([]Related_Place, len(found.related))
		for place, k in found.related {
			related[k] = {place_of(job, place.at), place.message}
		}
		findings[i] = {place_of(job, found.start), found.end.line, found.end.column, found.severity, found.message, related}
	}
	return findings
}

@(private = "file")
place_of :: proc(job: ^Job, location: Location) -> Place {
	return {shown_path(job, location.path), location.line, location.column}
}
