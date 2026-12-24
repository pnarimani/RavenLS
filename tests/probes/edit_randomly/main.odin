package edit_randomly

import "../../semantics"
import "core:fmt"
import "core:os"
import "core:strconv"

main :: proc() {
	edits := strconv.parse_int(os.args[1]) or_else 1000
	seed := strconv.parse_u64(os.args[2]) or_else 1
	result := semantics.edit_randomly(edits, seed)
	for disagreement in result.disagreements {
		fmt.println(disagreement)
	}
	fmt.printfln("%d edits, %d names compared, %d disagreements", result.edits, result.names, len(result.disagreements))
	os.exit(1 if len(result.disagreements) > 0 else 0)
}
