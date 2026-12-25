package coroutine_fixes

import "../../coroutines"
import "../../refactor"

@(private = "file")
Counts :: [coroutines.Rule]int

@(private)
check_fix :: proc(fix: ^Fix) {
	fix.inspection = {fix, inspect}
	refactor.check(&fix.plan)
}

@(private = "file")
inspect :: proc(data: rawptr, plan: ^refactor.Plan, checked: refactor.Checked_File) {
	fix := (^Fix)(data)
	if checked.path != fix.file.path {
		return
	}
	start, end := fix.found.start, fix.found.end
	before: Counts
	for finding in coroutines.find(checked.old_session, checked.old_file, fix.reach, start, end) {
		before[finding.rule] += 1
	}
	after: Counts
	start, end = refactor.new_offset(plan, checked.path, start), refactor.new_offset(plan, checked.path, end)
	for finding in coroutines.find(checked.new_session, checked.new_file, fix.reach, start, end) {
		after[finding.rule] += 1
		is_revealed := finding.rule == .Pending_Defer && fix.finding.rule == .Wrong_Release
		if after[finding.rule] > before[finding.rule] && !finding.is_hint && !is_revealed {
			refactor.refusef(plan, "the changed code would have another problem: %s", finding.message)
			return
		}
	}
	if after[fix.finding.rule] >= before[fix.finding.rule] {
		refactor.refuse(plan, "the changed code would still have this problem")
	}
}
