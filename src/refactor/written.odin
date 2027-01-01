package refactor

import "../sema"
import "../snapshot"
import "../syntax"
import "core:fmt"

check_written :: proc(plan: ^Plan, session: ^sema.Session, file: ^syntax.File) {
	ctx := plan.search.ctx
	code := new_text_of(plan, file)
	errors := len(syntax.errors(file))
	base := session.files.view
	cache := session.cache
	sema.end(session)

	edited := syntax.create(ctx.view.root.store.pool, file.path, file.version, code, file.uri)
	defer syntax.release(edited)
	view := snapshot.with_file(base, edited)
	defer snapshot.release(view)
	files := new_clone(snapshot.begin_files(view))
	defer snapshot.end_files(files)
	after := new_clone(sema.begin(files, cache, &ctx.cancellation))
	defer sema.end(after)

	if len(syntax.errors(edited)) > errors {
		refuse(plan, "the result would have a syntax error")
		return
	}
	offsets := make([dynamic]int)
	expected := make([dynamic]sema.Target)
	for change in plan.by_path[file.path].edits {
		for used in change.uses {
			append(&offsets, change.moved + used.at)
			append(&expected, moved_target(plan, used.target))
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
		if !is_cancelled(plan) {
			refuse(plan, fmt.aprintf("a new name would mean something else: %q", word_at(edited.text, offset)))
		}
		return
	}
}

@(private = "file")
word_at :: proc(code: string, start: int) -> string {
	end := start
	for end < len(code) && (code[end] == '_' || 'a' <= code[end] && code[end] <= 'z' || 'A' <= code[end] && code[end] <= 'Z' || '0' <= code[end] && code[end] <= '9' || code[end] >= 0x80) {
		end += 1
	}
	return code[start:end]
}
