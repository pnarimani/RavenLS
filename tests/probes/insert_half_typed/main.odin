package insert_half_typed

import "../../../src/workspace"
import "../../semantics"
import "../../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"

main :: proc() {
	sample_count := strconv.parse_int(os.args[1]) or_else 20
	total: semantics.Survival
	for path in os.args[2:] {
		resolver := testkit.open_resolver(os.dir(path))
		for survival, i in semantics.insert_half_typed_code(resolver, workspace.canonical_path(path), sample_count) {
			if survival.lost > 0 {
				fmt.printfln("%4d of %4d lost: %q\n               %s", survival.lost, survival.asked, semantics.HALF_TYPED[i], survival.examples[0])
			}
			if survival.next_lost > 0 {
				fmt.printfln("%4d of %4d lost in the next statement: %q\n               %s", survival.next_lost, survival.asked, semantics.HALF_TYPED[i], survival.next_examples[0])
			}
			total.asked += survival.asked
			total.lost += survival.lost
			total.next_lost += survival.next_lost
		}
		testkit.close_resolver(resolver)
	}
	fmt.printfln("%d receivers: %d lost, %d lost in the statement after it", total.asked, total.lost, total.next_lost)
}
