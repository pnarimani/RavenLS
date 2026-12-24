package refactor_code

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
	is_fine := true
	for names in os.args[2:] {
		packages := make([dynamic]string)
		for name in strings.split(names, "+") {
			folder, _ := strings.replace(name, ":", "/", 1)
			append(&packages, name if strings.has_prefix(name, "/") else testkit.path_in(ODIN_ROOT, folder))
		}
		report := semantics.refactor_and_check(&t, packages[:], stride)
		fmt.printfln("%s: %d expressions, %d extracted, %d given back by inline, %d extracted replacing all, %d of them given back, %d values, %d inlined, %d inlined with the other files closed, %d not offered, %d compiler runs, %d program runs, %d problems", names, report.expressions, report.extracted, report.restored, report.replaced, report.given_back, report.values, report.inlined, report.across, report.not_offered, report.compiles, report.runs, len(report.problems))
		for reason, count in report.refused {
			fmt.println("  refused", count, reason)
		}
		for reason, count in report.kept {
			fmt.println("  not inlined again", count, reason)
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
