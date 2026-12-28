package rename

import "../../refactor"
import "../../sema"
import "../../usages"
import "base:runtime"
import "core:fmt"
import "core:slice"

@(private = "file")
Result :: struct {
	plan:    ^Plan,
	edited:  ^usages.Search,
	subject: usages.Subject,
}

@(private)
check_result :: proc(plan: ^Plan) {
	if plan.subject.is_package {
		return
	}
	usages.release_packages(plan.search)
	edited: usages.Search
	usages.begin_edited(&edited, plan.search.ctx, refactor.edited_texts(plan))
	defer usages.end(&edited)

	result := Result {
		plan   = plan,
		edited = &edited,
	}
	declared := plan.subject.declarations[0]
	file := usages.file_at(&edited, declared.path)
	is_found: bool
	if result.subject, is_found = usages.subject_at(&edited, file, refactor.new_offset(plan, declared.path, declared.offset), .Name); !is_found || !is_same_subject(&result) {
		refactor.refuse(plan, fmt.aprintf("%q would mean something else where it is declared", plan.new_name))
		return
	}
	paths := make([dynamic]string)
	for edits in plan.files {
		append(&paths, edits.path)
	}
	for path in usages.candidates(plan.search, plan.subject, plan.new_name) {
		if !slice.contains(paths[:], path) {
			append(&paths, path)
		}
	}
	for path in paths {
		if refactor.is_cancelled(plan) || plan.reason != "" {
			return
		}
		check_file(&result, path)
		usages.trim(plan.search, usages.file_at(plan.search, path))
		usages.trim(&edited, usages.file_at(&edited, path))
	}
}

@(private = "file")
is_same_subject :: proc(result: ^Result) -> bool {
	old := result.plan.subject
	for target in old.declarations {
		moved := sema.Target{target.path, refactor.new_offset(result.plan, target.path, target.offset)}
		if !slice.contains(result.subject.declarations, moved) {
			return false
		}
	}
	return len(old.declarations) == len(result.subject.declarations)
}

@(private = "file")
check_file :: proc(result: ^Result, path: string) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	plan := result.plan
	old_file, new_file := usages.file_at(plan.search, path), usages.file_at(result.edited, path)
	if old_file == nil || new_file == nil || !refactor.is_as_planned(plan, old_file) {
		return
	}
	old_session, new_session := usages.session_for(plan.search, old_file), usages.session_for(result.edited, new_file)
	kept := usages.occurrences_in(plan.search, old_file, old_session, plan.new_name)
	renamed := usages.occurrences_in(result.edited, new_file, new_session, plan.new_name)
	next := 0
	for &occurrence in renamed {
		for next < len(kept) && refactor.new_offset(plan, path, kept[next].start) < occurrence.start {
			next += 1
		}
		if next < len(kept) && refactor.new_offset(plan, path, kept[next].start) == occurrence.start {
			if !refactor.is_unchanged(plan, &kept[next], &occurrence) {
				refactor.refuse(plan, fmt.aprintf("%q in %s would mean something else", plan.new_name, refactor.place_of(plan.search, old_file, kept[next].start)))
				return
			}
			continue
		}
		if !is_ours(result, &occurrence) {
			refactor.refuse(plan, fmt.aprintf("%q would mean something else in %s", plan.new_name, refactor.place_of(plan.search, new_file, occurrence.start)))
			return
		}
	}
}

@(private = "file")
is_ours :: proc(result: ^Result, occurrence: ^usages.Resolved) -> bool {
	return usages.is_subject(occurrence.session, occurrence.written, &result.subject) || usages.is_subject(occurrence.session, occurrence.symbol, &result.subject)
}
