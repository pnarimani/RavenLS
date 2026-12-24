package invert_ifs

import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"

main :: proc() {
	t: testing.T
	stride, _ := strconv.parse_int(os.args[1])
	shown := 10
	targets := make([dynamic]string)
	append(&targets, "darwin_arm64")
	total := semantics.Inversion_Report{}
	for argument in os.args[2:] {
		if strings.has_prefix(argument, "-target:") {
			append(&targets, strings.trim_prefix(argument, "-target:"))
			continue
		}
		if strings.has_prefix(argument, "-show:") {
			shown, _ = strconv.parse_int(strings.trim_prefix(argument, "-show:"))
			continue
		}
		folder, _ := strings.replace(argument, ":", "/", 1)
		report := semantics.invert_and_back(&t, argument if strings.has_prefix(argument, "/") else testkit.path_in(ODIN_ROOT, folder), stride, targets[:])
		fmt.printfln("%s: %d places, %d with nothing offered, %d with an empty branch, changed %v, refused %v, %d inverted back, %d of %d identical, %d compiler runs, %d problems", argument, report.places, report.unoffered, report.emptied, report.changed, report.refused, report.reverted, report.exact, report.compared, report.checks, len(report.problems))
		for problem in report.problems[:min(len(report.problems), shown)] {
			fmt.println("  problem", problem)
		}
		for different in report.differing[:min(len(report.differing), shown)] {
			fmt.println("  differs", different)
		}
		for refusal in report.refusals[:min(len(report.refusals), shown)] {
			fmt.println("  refused", refusal)
		}
		total.places += report.places
		total.unoffered += report.unoffered
		total.emptied += report.emptied
		total.reverted += report.reverted
		total.exact += report.exact
		total.compared += report.compared
		total.checks += report.checks
		for kind, count in report.changed {
			total.changed[kind] += count
		}
		for reason, count in report.refused {
			total.refused[reason] += count
		}
		for problem in report.problems {
			append(&total.problems, problem)
		}
	}
	fmt.printfln("total: %d places, %d with nothing offered, %d with an empty branch, changed %v, refused %v, %d inverted back, %d of %d identical, %d compiler runs, %d problems", total.places, total.unoffered, total.emptied, total.changed, total.refused, total.reverted, total.exact, total.compared, total.checks, len(total.problems))
	os.exit(0 if len(total.problems) == 0 else 1)
}
