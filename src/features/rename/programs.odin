package rename

import "../../refactor"
import "../../usages"
import "../../workspace"
import "core:fmt"

@(private)
check_program :: proc(plan: ^Plan) {
	for directory in usages.packages_with_name(plan.search, plan.subject.directory, plan.new_name) {
		shown := directory
		for root in plan.search.view.settings.roots {
			if workspace.is_inside(directory, root) {
				shown = directory[len(root) + 1:] if len(directory) > len(root) else "the workspace folder"
			}
		}
		refactor.refuse(plan, fmt.aprintf("the package in %s is already named %q, and a program needs different names", shown, plan.new_name))
		return
	}
}
