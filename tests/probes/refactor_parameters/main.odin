package refactor_parameters

import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"

main :: proc() {
	t: testing.T
	parameter_stride, _ := strconv.parse_int(os.args[1])
	expression_stride, _ := strconv.parse_int(os.args[2])
	is_fine := true
	for names in os.args[3:] {
		packages := make([dynamic]string)
		for name in strings.split(names, "+") {
			folder, _ := strings.replace(name, ":", "/", 1)
			append(&packages, name if strings.has_prefix(name, "/") else testkit.path_in(ODIN_ROOT, folder))
		}
		report := semantics.refactor_parameters(&t, packages[:], parameter_stride, expression_stride)
		fmt.printfln("%s: %d parameters, %d deleted; %d expressions, %d extracted, %d of %d taken back exactly; %d not offered, %d compiler runs, %d program runs, %d problems", names, report.parameters, report.deleted, report.expressions, report.extracted, report.returned, report.tried_back, report.not_offered, report.compiles, report.runs, len(report.problems))
		for reason, count in report.refused {
			fmt.println("  refused", count, reason)
		}
		for difference in report.differences {
			fmt.println("  differs", difference)
		}
		for problem in report.problems {
			fmt.println("  problem", problem)
		}
		is_fine &&= len(report.problems) == 0
	}
	os.exit(0 if is_fine else 1)
}
