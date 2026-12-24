package refactor

import "../sema"
import "../usages"

is_unchanged :: proc(plan: ^Plan, before, after: ^usages.Resolved, moved_within: ^Placed_Copy = nil) -> bool {
	old, had_target := sema.target_of(before.session, before.written, context.temp_allocator)
	new, has_target := sema.target_of(after.session, after.written, context.temp_allocator)
	if had_target != has_target {
		return before.written != nil && after.written != nil && before.written.kind == after.written.kind
	}
	if !had_target {
		return (before.written == nil) == (after.written == nil)
	}
	return new == moved_target(plan, old, moved_within)
}

moved_target :: proc(plan: ^Plan, target: sema.Target, moved_within: ^Placed_Copy = nil) -> sema.Target {
	if moved_within != nil && moved_within.copy.path == target.path && moved_within.copy.start <= target.offset && target.offset < moved_within.copy.end {
		return {moved_within.path, moved_within.at + target.offset - moved_within.copy.start}
	}
	return {target.path, new_offset(plan, target.path, target.offset)}
}
