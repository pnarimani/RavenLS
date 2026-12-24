package rename

import "../../usages"
import "core:fmt"

@(private = "file")
Comparison :: struct {
	plan:   ^Plan,
	target: string,
}

@(private)
check_other_targets :: proc(plan: ^Plan) {
	if !usages.is_named_through_a_type(plan.subject) {
		return
	}
	for target in usages.targets_with_variants(plan.search, plan.subject) {
		comparison := Comparison{plan, target.name}
		usages.visit_for_target(plan.search, plan.subject, target, &comparison, compare_with_plan)
		if plan.reason != "" || is_cancelled(plan) {
			return
		}
	}
}

@(private = "file")
compare_with_plan :: proc(usage: ^usages.Usage, comparison: ^Comparison) {
	plan := comparison.plan
	is_ours := usages.is_subject(usage.session, usage.written, plan.subject)
	if usage.file.text[usage.start:usage.end] != plan.subject.name || is_ours == is_planned(plan, usage.file.path, usage.start) {
		return
	}
	meaning := "this one only" if is_ours else "something else"
	refuse(plan, fmt.aprintf("%q in %s is %s for %s", plan.subject.name, place_of(plan.search, usage.file, usage.start), meaning, comparison.target))
}
