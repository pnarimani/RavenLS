package compare_usages

import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"
import "core:time"

SHOWN :: 40

main :: proc() {
	t: testing.T
	is_fine := true
	stride := 1
	for name in os.args[1:] {
		if strings.has_prefix(name, "-stride:") {
			stride, _ = strconv.parse_int(name[len("-stride:"):])
			continue
		}
		folder, _ := strings.replace(name, ":", "/", 1)
		directory := testkit.path_in(ODIN_ROOT, folder)
		client := semantics.start_for_usages(&t, directory)
		started := time.tick_now()
		report := semantics.compare_usages_in(client, directory, stride)
		elapsed := time.tick_since(started)
		fmt.printfln("%s: %d declarations, %d usages agreed, %d missing, %d wrong, %d unverified, %d through an alias, %d in generic code %s in %.1f s", name, report.declarations, report.agreed, len(report.missing), len(report.wrong), report.unverified, report.aliased, report.generic, report.problem, time.duration_seconds(elapsed))
		for difference, i in report.missing {
			if i < SHOWN {
				fmt.println("  missing", difference)
			}
		}
		for difference, i in report.wrong {
			if i < SHOWN {
				fmt.println("  wrong  ", difference)
			}
		}
		testkit.disconnect(client)
		is_fine &&= len(report.missing) == 0 && len(report.wrong) == 0 && report.problem == "" && report.declarations > 0
	}
	os.exit(0 if is_fine else 1)
}
