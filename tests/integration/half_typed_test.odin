package integration_tests

import "../semantics"
import "../testkit"
import "core:os"
import "core:path/filepath"
import "core:testing"

@(private = "file")
SAMPLES :: 15

@(test)
receivers_in_half_typed_code_keep_their_types :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for name in ([]string{"core/fmt/fmt.odin", "core/strings/builder.odin", "core/encoding/json/parser.odin"}) {
		path, _ := filepath.join({ODIN_ROOT, name})
		resolver := testkit.open_resolver(os.dir(path))
		defer testkit.close_resolver(resolver)
		for survival, i in semantics.insert_half_typed_code(resolver, path, SAMPLES) {
			testing.expectf(t, survival.asked == SAMPLES, "%q was only tried %d times", semantics.HALF_TYPED[i], survival.asked)
			for example in survival.examples {
				testing.expectf(t, false, "%q loses its receiver: %s", semantics.HALF_TYPED[i], example)
			}
			for example in survival.next_examples {
				testing.expectf(t, false, "%q spoils the next statement: %s", semantics.HALF_TYPED[i], example)
			}
		}
	}
}
