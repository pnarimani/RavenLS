package rename

import "../../refactor"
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
	for configuration in usages.configurations_with_variants(plan.search, plan.subject) {
		other := plan.search.view.settings.configurations[configuration]
		built := fmt.aprintf("the %s profile", other.profile) if other.profile != "" else other.target.name
		comparison := Comparison{plan, built}
		usages.visit_for_configuration(plan.search, plan.subject, configuration, &comparison, compare_with_plan)
		if plan.reason != "" || refactor.is_cancelled(plan) {
			return
		}
	}
}

@(private = "file")
compare_with_plan :: proc(usage: ^usages.Usage, comparison: ^Comparison) {
	plan := comparison.plan
	is_ours := usages.is_subject(usage.session, usage.written, plan.subject)
	if usage.file.text[usage.start:usage.end] != plan.subject.name || is_ours == refactor.is_planned(plan, usage.file.path, usage.start) {
		return
	}
	meaning := "this one only" if is_ours else "something else"
	refactor.refuse(plan, fmt.aprintf("%q in %s is %s for %s", plan.subject.name, refactor.place_of(plan.search, usage.file, usage.start), meaning, comparison.target))
}
