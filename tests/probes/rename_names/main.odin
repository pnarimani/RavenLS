package rename_names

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
		report := semantics.rename_and_back(&t, packages[:], stride, semantics.check_with_compiler)
		fmt.printfln("%s: %d names, %d renamed, %d renamed back (%d keep a link_name), %d refused, %d problems", names, report.names, report.renamed, report.reverted, report.linked, len(report.refused), len(report.problems))
		for reason in report.refused {
			fmt.println("  refused", reason)
		}
		for reason in report.refused_back {
			fmt.println("  refused back", reason)
		}
		for problem in report.problems {
			fmt.println("  problem", problem)
		}
		is_fine &&= len(report.problems) == 0 && report.renamed > 0
	}
	os.exit(0 if is_fine else 1)
}
