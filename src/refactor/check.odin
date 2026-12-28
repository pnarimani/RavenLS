package refactor

import "../sema"
import "../syntax"
import "../usages"
import "base:runtime"
import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:slice"

@(private)
Placed_Copy :: struct {
	copy: Copy,
	path: string,
	at:   int,
}

Checked_File :: struct {
	path:                     string,
	old_file, new_file:       ^syntax.File,
	old_session, new_session: ^sema.Session,
}

Inspection :: struct {
	data:    rawptr,
	inspect: proc(data: rawptr, plan: ^Plan, file: Checked_File),
}

@(private = "file")
Check :: struct {
	plan:     ^Plan,
	edited:   ^usages.Search,
	declared: []sema.Target,
}

@(private = "file")
Source_Range :: struct {
	path:       string,
	start, end: int,
}

@(private = "file")
Source :: struct {
	file:    ^syntax.File,
	session: ^sema.Session,
	found:   []sema.Occurrence,
}

check :: proc(plan: ^Plan) {
	sort(plan)
	usages.release_packages(plan.search)
	edited: usages.Search
	usages.begin_edited(&edited, plan.search.ctx, edited_texts(plan))
	defer usages.end(&edited)

	checked := Check {
		plan     = plan,
		edited   = &edited,
		declared = make([]sema.Target, plan.declarations),
	}
	paths := make([dynamic]string)
	for file in plan.files {
		append(&paths, file.path)
		for edit in file.edits {
			for declaring in edit.declares {
				checked.declared[declaring.declared] = {file.path, edit.moved + declaring.at}
			}
		}
	}
	for path in plan.also {
		if !slice.contains(paths[:], path) {
			append(&paths, path)
		}
	}
	for path in paths {
		if is_cancelled(plan) || plan.reason != "" {
			return
		}
		check_file(&checked, path)
		usages.trim(plan.search, usages.file_at(plan.search, path))
		usages.trim(&edited, usages.file_at(&edited, path))
	}
}

@(private = "file")
check_file :: proc(checked: ^Check, path: string) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	plan := checked.plan
	old_file, new_file := usages.file_at(plan.search, path), usages.file_at(checked.edited, path)
	if old_file == nil || new_file == nil {
		refusef(plan, "%s cannot be read", path)
		return
	}
	if len(usages.syntax_errors(checked.edited, new_file)) > len(usages.syntax_errors(plan.search, old_file)) {
		refuse(plan, "the result would have a syntax error")
		return
	}
	new_session := usages.session_for(checked.edited, new_file)
	edits: []Edit
	if found := plan.by_path[path]; found != nil {
		edits = found.edits[:]
	}
	sources := make(map[Source_Range]Source, context.temp_allocator)
	offsets := make([dynamic]int, context.temp_allocator)
	for edit in edits {
		for copied in edit.copies {
			source := source_of_copy(checked, &sources, copied)
			for occurrence in source.found {
				append(&offsets, occurrence.start - copied.start + edit.moved + copied.at)
			}
		}
		for used in edit.uses {
			append(&offsets, edit.moved + used.at)
		}
	}
	slice.sort(offsets[:])
	after := sema.occurrences_at(new_session, new_file, offsets[:], context.temp_allocator)
	for edit in edits {
		for copied in edit.copies {
			placed := Placed_Copy{copied, path, edit.moved + copied.at}
			check_copy(checked, placed, source_of_copy(checked, &sources, copied), after, new_session)
		}
		for used in edit.uses {
			check_use(checked, used, edit.moved + used.at, old_file, edit.start, after, new_file, new_session)
		}
	}
	old_session := usages.session_for(plan.search, old_file)
	for word in plan.watched {
		check_word(checked, word, edits, old_file, old_session, new_file, new_session)
	}
	if plan.inspection.inspect != nil && plan.reason == "" {
		plan.inspection.inspect(plan.inspection.data, plan, {path, old_file, new_file, old_session, new_session})
	}
}

@(private = "file")
source_of_copy :: proc(checked: ^Check, sources: ^map[Source_Range]Source, copied: Copy) -> Source {
	range := Source_Range{copied.path, copied.start, copied.end}
	if source, is_known := sources[range]; is_known {
		return source
	}
	source: Source
	source.file = usages.file_at(checked.plan.search, copied.path)
	if source.file == nil || copied.end > len(source.file.text) {
		refuse(checked.plan, CHANGED_WHILE_PLANNING)
		return {}
	}
	source.session = usages.session_for(checked.plan.search, source.file)
	offsets := identifiers_in(source.file.text, copied.start, copied.end)
	source.found = sema.occurrences_at(source.session, source.file, offsets, context.temp_allocator)
	sources[range] = source
	return source
}

@(private = "file")
occurrence_starting_at :: proc(found: []sema.Occurrence, offset: int) -> (occurrence: sema.Occurrence, ok: bool) {
	at := slice.binary_search_by(found, offset, proc(occurrence: sema.Occurrence, offset: int) -> slice.Ordering {
		return slice.cmp(occurrence.start, offset)
	}) or_return
	return found[at], true
}

@(private = "file")
check_copy :: proc(checked: ^Check, placed: Placed_Copy, source: Source, after: []sema.Occurrence, new_session: ^sema.Session) {
	plan := checked.plan
	for occurrence in source.found {
		moved := placed
		old := usages.Resolved{occurrence, source.session}
		new: usages.Resolved
		if found, is_found := occurrence_starting_at(after, occurrence.start + placed.at - placed.copy.start); is_found {
			new = {found, new_session}
		}
		if occurrence.written == nil && !names_a_part(occurrence.path) {
			refusef(plan, "%q is unknown, so the change cannot be checked", source.file.text[occurrence.start:occurrence.end])
			return
		}
		if new.path == nil || !is_unchanged(plan, &old, &new, &moved) {
			name := source.file.text[occurrence.start:occurrence.end]
			refusef(plan, "%q would mean something else after the change, in %s", name, place_of(plan.search, source.file, occurrence.start))
			return
		}
	}
}

@(private = "file")
names_a_part :: proc(path: []^ast.Node) -> bool {
	if len(path) < 2 {
		return false
	}
	node := path[len(path) - 1]
	#partial switch parent in path[len(path) - 2].derived {
	case ^ast.Selector_Expr:
		return parent.field == node
	case ^ast.Implicit_Selector_Expr, ^ast.Attribute:
		return true
	case ^ast.Field_Value:
		return parent.field == node
	}
	return false
}

@(private = "file")
check_use :: proc(checked: ^Check, used: Use, at: int, old_file: ^syntax.File, place: int, after: []sema.Occurrence, new_file: ^syntax.File, new_session: ^sema.Session) {
	plan := checked.plan
	expected: sema.Target
	if declared, is_new := used.declared.?; is_new {
		expected = checked.declared[declared]
	} else {
		expected = moved_target(plan, used.target)
	}
	found, is_found := occurrence_starting_at(after, at)
	if is_found {
		if target, is_declared := sema.target_of(new_session, found.written, context.temp_allocator); is_declared && target == expected {
			return
		}
	}
	name := found.start < found.end ? new_file.text[found.start:found.end] : "a name"
	refuse(plan, fmt.aprintf("%q would mean something else at %s", name, place_of(plan.search, old_file, place)))
}

@(private = "file")
check_word :: proc(checked: ^Check, word: string, edits: []Edit, old_file: ^syntax.File, old_session: ^sema.Session, new_file: ^syntax.File, new_session: ^sema.Session) {
	plan := checked.plan
	kept := usages.occurrences_in(plan.search, old_file, old_session, word)
	found := usages.occurrences_in(checked.edited, new_file, new_session, word)
	next := 0
	for &occurrence in found {
		if is_in_new_text(edits, occurrence.start) {
			continue
		}
		for next < len(kept) && (is_replaced(edits, kept[next].start) || new_offset(plan, old_file.path, kept[next].start) < occurrence.start) {
			next += 1
		}
		if next >= len(kept) || new_offset(plan, old_file.path, kept[next].start) != occurrence.start {
			continue
		}
		if !is_unchanged(plan, &kept[next], &occurrence) {
			refusef(plan, "%q would mean something else in %s", word, place_of(plan.search, old_file, kept[next].start))
			return
		}
	}
}

@(private = "file")
is_in_new_text :: proc(edits: []Edit, offset: int) -> bool {
	after, _ := slice.binary_search_by(edits, offset, proc(edit: Edit, offset: int) -> slice.Ordering {
		return .Greater if edit.moved > offset else .Less
	})
	#reverse for edit in edits[:after] {
		if offset < edit.moved + len(edit.text) {
			return true
		}
		if len(edit.text) > 0 {
			break
		}
	}
	return false
}

@(private = "file")
is_replaced :: proc(edits: []Edit, offset: int) -> bool {
	after, _ := slice.binary_search_by(edits, offset, proc(edit: Edit, offset: int) -> slice.Ordering {
		return .Greater if edit.start > offset else .Less
	})
	return after > 0 && offset < edits[after - 1].end
}

identifiers_in :: proc(code: string, start, end: int, allocator := context.temp_allocator) -> []int {
	offsets := make([dynamic]int, allocator)
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code[start:end], "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	for {
		token := tokenizer.scan(&scanner)
		if token.kind == .EOF {
			return offsets[:]
		}
		if token.kind == .Ident {
			append(&offsets, start + token.pos.offset)
		}
	}
}
