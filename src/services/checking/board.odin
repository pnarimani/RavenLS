package checking

import "../../compiler"
import "../../arenas"
import "../../lsp"
import "../../service"
import "../../syntax"
import "../../text"
import "../../trace"
import "../../workspace"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:hash/xxhash"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"

MAX_PARSE_ERRORS :: 100

@(private)
PROBLEM_ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 16 << 10,
	keep_bytes = 256 << 10,
	max_free   = 16,
}

Result :: struct {
	files:            []compiler.File_Problems,
	accepted:         []u64,
	covered:          []string,
	single_file:      string,
	is_syntax_only:   bool,
	replaces_library: bool,
	arena:            ^virtual.Arena,
}

Publish :: proc(data: rawptr, params: lsp.Publish_Diagnostics_Params)

Board :: struct {
	client:    ^lsp.Client,
	data:      rawptr,
	publish:   Publish,
	entries:   map[string]^Entry,
	pool:      arenas.Pool,
	allocator: runtime.Allocator,
}

@(private)
Entry :: struct {
	path:           string,
	file:           ^syntax.File,
	is_open:        bool,
	is_library:     bool,
	fingerprint:    u64,
	accepted:       u64,
	parsed:         Problem_List,
	found:          Problem_List,
	elsewhere:      Problem_List,
	greyed:         Problem_List,
	coroutines:     Problem_List,
	is_unconfirmed: bool,
	shows_problems: bool,
	published:      u64,
}

@(private)
Problem_List :: struct {
	arena: ^virtual.Arena,
	items: [dynamic]compiler.Problem,
}

init_board :: proc(board: ^Board, client: ^lsp.Client, data: rawptr, publish: Publish, allocator := context.allocator) {
	board.client = client
	board.data = data
	board.publish = publish
	board.allocator = allocator
	board.entries = make(map[string]^Entry, allocator)
	arenas.init(&board.pool, PROBLEM_ARENA_LIMITS, allocator)
}

destroy_board :: proc(board: ^Board) {
	for _, entry in board.entries {
		destroy_entry(board, entry)
	}
	delete(board.entries)
	arenas.destroy(&board.pool)
}

show_document :: proc(board: ^Board, file: ^syntax.File) {
	trace.zone("checking: show document", file.path)
	entry := entry_for(board, file)
	previous := entry.file

	parsed := begin_list(board)
	add_parse_errors(&parsed, file)
	drop_repeated_syntax(entry)
	expected := slice.clone_to_dynamic(entry.parsed.items[:], context.temp_allocator)
	if previous.id != file.id {
		carry_over(&entry.found.items, previous.text, file.text)
		carry_over(&entry.elsewhere.items, previous.text, file.text)
		carry_over(&expected, previous.text, file.text)
		carry_over(&entry.coroutines.items, previous.text, file.text)
		stretch_over(&entry.greyed.items, previous.text, file.text)
		move_related(board, previous, file)
	}
	is_unchanged := len(parsed.items) == len(entry.parsed.items) && same_problems(expected[:], parsed.items[:])

	replace_file(entry, file)
	entry.is_open = true
	entry.is_unconfirmed = true
	replace_list(board, &entry.parsed, parsed)
	if !is_unchanged {
		publish_entry(board, entry)
	}
}

close_document :: proc(board: ^Board, path: string) {
	entry := board.entries[path]
	if entry == nil {
		return
	}
	if entry.accepted != entry.fingerprint {
		drop_repeated_syntax(entry)
		for problem in entry.parsed.items {
			add_problem(&entry.found, problem)
		}
	}
	replace_list(board, &entry.parsed, begin_list(board))
	replace_list(board, &entry.greyed, begin_list(board))
	replace_list(board, &entry.coroutines, begin_list(board))
	entry.is_open = false
	entry.is_unconfirmed = false
	publish_entry(board, entry)
}

grey_out :: proc(board: ^Board, path: string, inactive: service.Inactive_Code, message: string) {
	entry := board.entries[path]
	if entry == nil || !entry.is_open || entry.file.id != inactive.file {
		return
	}
	greyed := begin_list(board)
	for problem in entry.greyed.items {
		if is_within(problem, inactive.lingering) && !is_blank(entry.file.text, problem.start, problem.end) {
			add_problem(&greyed, problem)
		}
	}
	for span in inactive.spans {
		if !is_blank(entry.file.text, span.start, span.end) {
			add_problem(&greyed, {start = span.start, end = span.end, severity = .Hint, message = message, tags = {.Unnecessary}})
		}
	}
	slice.sort_by(greyed.items[:], proc(a, b: compiler.Problem) -> bool {
		return a.start < b.start
	})
	is_unchanged := same_problems(greyed.items[:], entry.greyed.items[:])
	replace_list(board, &entry.greyed, greyed)
	if !is_unchanged {
		publish_entry(board, entry)
	}
}

warn_about_coroutines :: proc(board: ^Board, path: string, found: service.Coroutine_Problems) {
	entry := board.entries[path]
	if entry == nil || !entry.is_open || entry.file.id != found.file {
		return
	}
	warned := begin_list(board)
	for problem in found.problems {
		related := make([dynamic]compiler.Related, context.temp_allocator)
		for cause in problem.causes {
			if cause.path != "" {
				append(&related, compiler.Related{cause.path, cause.start, cause.end, cause.message, cause.location, cause.version, false})
			}
		}
		severity := lsp.Diagnostic_Severity.Hint if problem.is_hint else .Warning
		add_problem(&warned, {start = problem.start, end = problem.end, severity = severity, message = problem.message, related = related[:]})
	}
	is_unchanged := same_problems(warned.items[:], entry.coroutines.items[:]) && same_causes(warned.items[:], entry.coroutines.items[:])
	replace_list(board, &entry.coroutines, warned)
	if !is_unchanged {
		publish_entry(board, entry)
	}
}

@(private = "file")
same_causes :: proc(a, b: []compiler.Problem) -> bool {
	for problem, i in a {
		if len(problem.related) != len(b[i].related) {
			return false
		}
		for related, k in problem.related {
			other := b[i].related[k]
			if related.path != other.path || related.start != other.start || related.end != other.end || related.message != other.message {
				return false
			}
		}
	}
	return true
}

@(private = "file")
is_within :: proc(problem: compiler.Problem, spans: []service.Span) -> bool {
	for span in spans {
		if span.start <= problem.start && problem.end <= span.end {
			return true
		}
	}
	return false
}

@(private = "file")
is_blank :: proc(code: string, start, end: int) -> bool {
	return strings.trim_space(code[clamp(start, 0, len(code)):clamp(end, 0, len(code))]) == ""
}

remove_file :: proc(board: ^Board, path: string) {
	if entry := board.entries[path]; entry != nil && !entry.is_open {
		clear(&entry.found.items)
		clear(&entry.elsewhere.items)
		publish_entry(board, entry)
	}
	forget_calls(board, path, proc(call, removed: string) -> bool {
		return call == removed
	})
}

apply_result :: proc(board: ^Board, result: Result) {
	trace.zone("checking: apply result")
	affected := make([dynamic]^Entry, context.temp_allocator)
	for _, entry in board.entries {
		if is_covered(entry, result) {
			remove_outdated(board, entry, result)
			append(&affected, entry)
		}
	}
	for reported in result.files {
		entry := entry_for(board, reported.file)
		entry.is_library = reported.is_library
		if !slice.contains(affected[:], entry) {
			remove_outdated(board, entry, result)
			append(&affected, entry)
		}
		problems := slice.clone_to_dynamic(reported.problems, context.temp_allocator)
		if entry.is_open {
			carry_over(&problems, reported.file.text, entry.file.text)
		} else {
			move_to(entry, reported.file)
		}
		for problem in problems {
			add_finding(&entry.found, problem)
		}
	}
	for entry in affected {
		drop_spoken_for(entry)
		if slice.contains(result.accepted, entry.fingerprint) {
			entry.accepted = entry.fingerprint
		}
		publish_entry(board, entry)
	}
}

apply_elsewhere :: proc(board: ^Board, result: Result) {
	reported := make(map[^Entry][]compiler.Problem, context.temp_allocator)
	for file_result in result.files {
		entry := entry_for(board, file_result.file)
		if !entry.is_open {
			move_to(entry, file_result.file)
		} else if entry.file.text != file_result.file.text {
			reported[entry] = entry.elsewhere.items[:]
			continue
		}
		entry.is_library = file_result.is_library
		reported[entry] = file_result.problems
	}
	affected := make([dynamic]^Entry, context.temp_allocator)
	for _, entry in board.entries {
		if len(entry.elsewhere.items) > 0 || entry in reported {
			append(&affected, entry)
		}
	}
	for entry in affected {
		replacement := begin_list(board)
		for problem in reported[entry] or_else nil {
			if !holds_finding(entry.found.items[:], problem) {
				add_problem(&replacement, problem)
			}
		}
		is_unchanged := same_problems(replacement.items[:], entry.elsewhere.items[:])
		replace_list(board, &entry.elsewhere, replacement)
		if !is_unchanged {
			publish_entry(board, entry)
		}
	}
}

settle :: proc(board: ^Board, newest_seen: syntax.File_Id) {
	unconfirmed := make([dynamic]^Entry, context.temp_allocator)
	for _, entry in board.entries {
		if entry.is_unconfirmed && entry.file.id <= newest_seen {
			append(&unconfirmed, entry)
		}
	}
	for entry in unconfirmed {
		publish_entry(board, entry)
	}
}

keep_only :: proc(board: ^Board, directories: []string, keeps_library: bool) {
	forgotten := make([dynamic]^Entry, context.temp_allocator)
	for _, entry in board.entries {
		is_kept := keeps_library if entry.is_library else slice.contains(directories, os.dir(entry.path))
		if !is_kept && (len(entry.found.items) > 0 || len(entry.elsewhere.items) > 0) {
			append(&forgotten, entry)
		}
	}
	for entry in forgotten {
		clear(&entry.found.items)
		clear(&entry.elsewhere.items)
		publish_entry(board, entry)
	}
	forget_calls(board, directories, proc(call: string, kept: []string) -> bool {
		return !slice.contains(kept, os.dir(call))
	})
}

forget_findings :: proc(board: ^Board) {
	keep_only(board, nil, false)
}

@(private = "file")
is_covered :: proc(entry: ^Entry, result: Result) -> bool {
	if entry.is_library {
		return result.replaces_library
	}
	return entry.path == result.single_file || slice.contains(result.covered, os.dir(entry.path))
}

@(private = "file")
remove_outdated :: proc(board: ^Board, entry: ^Entry, result: Result) {
	kept := begin_list(board)
	for problem in entry.found.items {
		survivor := problem
		if !result.is_syntax_only || problem.is_syntax {
			survivor.unchecked = without(problem.unchecked, result, is_checked_call)
			if len(survivor.unchecked) == 0 {
				continue
			}
		}
		add_problem(&kept, survivor)
	}
	replace_list(board, &entry.found, kept)
}

@(private = "file")
is_checked_call :: proc(call: string, result: Result) -> bool {
	return call == result.single_file || slice.contains(result.covered, os.dir(call))
}

@(private = "file")
without :: proc(calls: []string, data: $T, is_gone: proc(call: string, data: T) -> bool) -> []string {
	left := make([dynamic]string, context.temp_allocator)
	for call in calls {
		if !is_gone(call, data) {
			append(&left, call)
		}
	}
	return left[:]
}

@(private = "file")
forget_calls :: proc(board: ^Board, data: $T, is_gone: proc(call: string, data: T) -> bool) {
	affected := make([dynamic]^Entry, context.temp_allocator)
	for _, entry in board.entries {
		kept := 0
		for problem in entry.found.items {
			survivor := problem
			if len(problem.unchecked) > 0 {
				left := without(problem.unchecked, data, is_gone)
				copy(problem.unchecked, left)
				survivor.unchecked = problem.unchecked[:len(left)]
				if len(survivor.unchecked) == 0 {
					continue
				}
			}
			entry.found.items[kept] = survivor
			kept += 1
		}
		if kept < len(entry.found.items) {
			resize(&entry.found.items, kept)
			append(&affected, entry)
		}
	}
	for entry in affected {
		publish_entry(board, entry)
	}
}

@(private = "file")
add_finding :: proc(list: ^Problem_List, problem: compiler.Problem) {
	calls := make([dynamic]string, context.temp_allocator)
	for related in problem.related {
		if related.is_call_site && !slice.contains(calls[:], related.path) {
			append(&calls, related.path)
		}
	}
	if len(calls) > 0 {
		#reverse for known, i in list.items {
			if len(known.unchecked) == 0 || !is_same_finding(known, problem) {
				continue
			}
			for call in known.unchecked {
				if !slice.contains(calls[:], call) {
					append(&calls, call)
				}
			}
			ordered_remove(&list.items, i)
		}
	}
	found := problem
	found.unchecked = calls[:]
	add_problem(list, found)
}

@(private)
is_same_finding :: proc(a, b: compiler.Problem) -> bool {
	first_a, _, _ := strings.partition(a.message, "\n")
	first_b, _, _ := strings.partition(b.message, "\n")
	return a.start == b.start && a.end == b.end && first_a == first_b
}

@(private = "file")
entry_for :: proc(board: ^Board, file: ^syntax.File) -> ^Entry {
	if entry, is_known := board.entries[file.path]; is_known {
		return entry
	}
	entry := new(Entry, board.allocator)
	entry.path = strings.clone(file.path, board.allocator)
	entry.file = syntax.retain(file)
	entry.fingerprint = compiler.fingerprint_of(file.text)
	entry.parsed = begin_list(board)
	entry.found = begin_list(board)
	entry.elsewhere = begin_list(board)
	entry.greyed = begin_list(board)
	entry.coroutines = begin_list(board)
	board.entries[entry.path] = entry
	return entry
}

@(private = "file")
destroy_entry :: proc(board: ^Board, entry: ^Entry) {
	arenas.release(&board.pool, entry.parsed.arena)
	arenas.release(&board.pool, entry.found.arena)
	arenas.release(&board.pool, entry.elsewhere.arena)
	arenas.release(&board.pool, entry.greyed.arena)
	arenas.release(&board.pool, entry.coroutines.arena)
	syntax.release(entry.file)
	delete(entry.path, board.allocator)
	free(entry, board.allocator)
}

@(private = "file")
replace_file :: proc(entry: ^Entry, file: ^syntax.File) {
	syntax.retain(file)
	syntax.release(entry.file)
	entry.file = file
	entry.fingerprint = compiler.fingerprint_of(file.text)
}

@(private = "file")
move_to :: proc(entry: ^Entry, file: ^syntax.File) {
	carry_over(&entry.found.items, entry.file.text, file.text)
	carry_over(&entry.elsewhere.items, entry.file.text, file.text)
	carry_over(&entry.coroutines.items, entry.file.text, file.text)
	replace_file(entry, file)
}

@(private = "file")
drop_spoken_for :: proc(entry: ^Entry) {
	kept := 0
	for problem in entry.elsewhere.items {
		if !holds_finding(entry.found.items[:], problem) {
			entry.elsewhere.items[kept] = problem
			kept += 1
		}
	}
	resize(&entry.elsewhere.items, kept)
}

@(private = "file")
begin_list :: proc(board: ^Board) -> Problem_List {
	arena := arenas.acquire(&board.pool)
	return {arena, make([dynamic]compiler.Problem, virtual.arena_allocator(arena))}
}

@(private = "file")
replace_list :: proc(board: ^Board, list: ^Problem_List, replacement: Problem_List) {
	arenas.release(&board.pool, list.arena)
	list^ = replacement
}

@(private = "file")
add_problem :: proc(list: ^Problem_List, problem: compiler.Problem) {
	append(&list.items, copy_problem(problem, list.items.allocator))
}

@(private)
copy_problem :: proc(problem: compiler.Problem, allocator: runtime.Allocator) -> compiler.Problem {
	copied := problem
	copied.message = strings.clone(problem.message, allocator)
	copied.label = strings.clone(problem.label, allocator)
	copied.tags = slice.clone(problem.tags, allocator)
	copied.unchecked = slice.clone(problem.unchecked, allocator)
	for &call in copied.unchecked {
		call = strings.clone(call, allocator)
	}
	copied.related = slice.clone(problem.related, allocator)
	for &related in copied.related {
		related.path = strings.clone(related.path, allocator)
		related.message = strings.clone(related.message, allocator)
		related.location.uri = strings.clone(related.location.uri, allocator)
	}
	return copied
}

@(private = "file")
is_documentation :: proc(path: string) -> bool {
	slashed, _ := strings.replace_all(os.dir(path), "\\", "/", context.temp_allocator)
	return strings.has_suffix(slashed, "/base/builtin") || strings.has_suffix(slashed, "/base/intrinsics")
}

@(private = "file")
add_parse_errors :: proc(list: ^Problem_List, file: ^syntax.File) {
	if is_documentation(file.path) || strings.trim_space(file.text) == "" {
		return
	}
	for error in syntax.errors(file) {
		if len(list.items) == MAX_PARSE_ERRORS {
			return
		}
		start, end := compiler.range_at(file.text, error.offset)
		add_problem(list, {start = start, end = end, severity = .Error, is_syntax = true, message = error.message})
	}
}

@(private = "file")
drop_repeated_syntax :: proc(entry: ^Entry) {
	kept := 0
	for problem in entry.found.items {
		if !is_repeated(entry, problem) {
			entry.found.items[kept] = problem
			kept += 1
		}
	}
	resize(&entry.found.items, kept)
}

@(private = "file")
is_repeated :: proc(entry: ^Entry, problem: compiler.Problem) -> bool {
	if !problem.is_syntax {
		return false
	}
	line := text.line_at(entry.file.lines, problem.start)
	for parsed in entry.parsed.items {
		if text.line_at(entry.file.lines, parsed.start) == line {
			return true
		}
	}
	return false
}

@(private = "file")
same_problems :: proc(a, b: []compiler.Problem) -> bool {
	if len(a) != len(b) {
		return false
	}
	for problem, i in a {
		if problem.start != b[i].start || problem.end != b[i].end || problem.message != b[i].message || problem.label != b[i].label {
			return false
		}
	}
	return true
}

@(private = "file")
move_related :: proc(board: ^Board, old, new: ^syntax.File) {
	edits := edits_between(old.text, new.text)
	for _, entry in board.entries {
		for problems in ([][]compiler.Problem{entry.found.items[:], entry.elsewhere.items[:], entry.coroutines.items[:]}) {
			for &problem in problems {
				move_places(&problem, edits, old, new)
			}
		}
	}
}

@(private = "file")
move_places :: proc(problem: ^compiler.Problem, edits: []Edit_Span, old, new: ^syntax.File) {
	kept := 0
	for &related in problem.related {
		if related.version == old.id {
			start, end := move_range(edits, related.start, related.end) or_continue
			related.start = start
			related.end = end
			related.version = new.id
		}
		problem.related[kept] = related
		kept += 1
	}
	problem.related = problem.related[:kept]
}

@(private = "file")
publish_entry :: proc(board: ^Board, entry: ^Entry) {
	trace.zone("checking: publish entry", entry.path)
	context.allocator = context.temp_allocator
	shown := visible_problems(entry)
	entry.is_unconfirmed = false
	if entry.is_open || len(shown) > 0 || entry.shows_problems {
		params := lsp.Publish_Diagnostics_Params {
			uri         = entry.file.uri,
			version     = entry.file.version if entry.is_open else nil,
			diagnostics = make([]lsp.Diagnostic, len(shown)),
		}
		for problem, i in shown {
			params.diagnostics[i] = diagnostic_from(board, entry, problem)
		}
		encoded, _ := json.marshal(params)
		if fingerprint := u64(xxhash.XXH3_64(encoded)); fingerprint != entry.published {
			entry.published = fingerprint
			entry.shows_problems = len(shown) > 0
			board.publish(board.data, params)
		}
	}
	if !entry.is_open && len(entry.found.items) == 0 && len(entry.elsewhere.items) == 0 {
		delete_key(&board.entries, entry.path)
		destroy_entry(board, entry)
	}
}

@(private = "file")
visible_problems :: proc(entry: ^Entry) -> []compiler.Problem {
	shown := make([dynamic]compiler.Problem)
	if entry.accepted != entry.fingerprint {
		append(&shown, ..entry.parsed.items[:])
	}
	for problem in entry.found.items {
		if !is_repeated(entry, problem) {
			append(&shown, problem)
		}
	}
	for problem in entry.elsewhere.items {
		if !holds_finding(shown[:], problem) && !is_repeated(entry, problem) {
			append(&shown, problem)
		}
	}
	append(&shown, ..entry.coroutines.items[:])
	append(&shown, ..entry.greyed.items[:])
	slice.stable_sort_by(shown[:], proc(a, b: compiler.Problem) -> bool {
		return a.start < b.start
	})
	return shown[:]
}

@(private = "file")
holds_finding :: proc(problems: []compiler.Problem, wanted: compiler.Problem) -> bool {
	for known in problems {
		if is_same_finding(known, wanted) {
			return true
		}
	}
	return false
}

@(private = "file")
labelled :: proc(problem: compiler.Problem) -> string {
	if problem.label == "" {
		return problem.message
	}
	return fmt.aprintf("[%s] %s", problem.label, problem.message)
}

@(private = "file")
diagnostic_from :: proc(board: ^Board, entry: ^Entry, problem: compiler.Problem) -> lsp.Diagnostic {
	understood := board.client.capabilities.text_document.publish_diagnostics
	diagnostic := lsp.Diagnostic {
		range    = text.range_at(entry.file.text, entry.file.lines, problem.start, problem.end, board.client.encoding),
		severity = problem.severity,
		source   = "odin",
		message  = labelled(problem),
	}
	tags := make([dynamic]lsp.Diagnostic_Tag)
	for tag in problem.tags {
		if slice.contains(understood.tag_support.value_set, tag) {
			append(&tags, tag)
		}
	}
	diagnostic.tags = tags[:]
	if len(problem.related) == 0 {
		return diagnostic
	}

	related := make([dynamic]lsp.Related_Information)
	for place in problem.related {
		location := place.location
		if other := board.entries[place.path]; other != nil && other.is_open {
			if other.file.id != place.version {
				continue
			}
			location.range = text.range_at(other.file.text, other.file.lines, place.start, place.end, board.client.encoding)
		}
		append(&related, lsp.Related_Information{location, place.message})
	}
	if understood.related_information {
		diagnostic.related_information = related[:]
		return diagnostic
	}
	message := strings.builder_make()
	strings.write_string(&message, labelled(problem))
	for place in related {
		start := place.location.range.start
		path, _ := workspace.path_from_uri(place.location.uri)
		fmt.sbprintf(&message, "\n\t%s: %s:%d:%d", place.message, os.base(path), start.line + 1, start.character + 1)
	}
	diagnostic.message = strings.to_string(message)
	return diagnostic
}
