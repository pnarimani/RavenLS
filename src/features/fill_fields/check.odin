package fill_fields

import "../../refactor"
import "../../sema"
import "../../snapshot"
import "../../syntax"
import "core:fmt"
import "core:slice"

@(private)
check_fill :: proc(plan: ^refactor.Plan, session: ^sema.Session, file: ^syntax.File) {
	ctx := plan.search.ctx
	code := refactor.new_text_of(plan, file)
	errors := len(syntax.errors(file))
	view := new_clone(session.files.view^)
	cache := session.cache
	sema.end(session)

	edited := syntax.create(ctx.view.sources.pool, file.path, file.version, code, file.uri)
	defer syntax.release(edited)
	view.open_files = with_file(view.open_files, edited)
	files := new_clone(snapshot.begin_files(view))
	defer snapshot.end_files(files)
	after := new_clone(sema.begin(files, cache, &ctx.cancellation))
	defer sema.end(after)

	if len(syntax.errors(edited)) > errors {
		refactor.refuse(plan, "the result would have a syntax error")
		return
	}
	offsets := make([dynamic]int)
	expected := make([dynamic]sema.Target)
	for change in plan.by_path[file.path].edits {
		for used in change.uses {
			append(&offsets, change.moved + used.at)
			append(&expected, refactor.moved_target(plan, used.target))
		}
	}
	found := sema.occurrences_at(after, edited, offsets[:], context.temp_allocator)
	next := 0
	for offset, i in offsets {
		for next < len(found) && found[next].start < offset {
			next += 1
		}
		if next < len(found) && found[next].start == offset {
			if target, is_declared := sema.target_of(after, found[next].written, context.temp_allocator); is_declared && target == expected[i] {
				continue
			}
		}
		if !refactor.is_cancelled(plan) {
			refactor.refuse(plan, fmt.aprintf("a new name would mean something else: %q", name_at(edited.text, offset)))
		}
		return
	}
}

@(private = "file")
name_at :: proc(code: string, start: int) -> string {
	end := start
	for end < len(code) && (code[end] == '_' || 'a' <= code[end] && code[end] <= 'z' || 'A' <= code[end] && code[end] <= 'Z' || '0' <= code[end] && code[end] <= '9' || code[end] >= 0x80) {
		end += 1
	}
	return code[start:end]
}

@(private = "file")
with_file :: proc(open_files: []^syntax.File, edited: ^syntax.File) -> []^syntax.File {
	files := slice.clone_to_dynamic(open_files)
	for &file in files {
		if file.path == edited.path {
			file = edited
			return files[:]
		}
	}
	append(&files, edited)
	return files[:]
}
