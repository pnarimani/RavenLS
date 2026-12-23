package bench

import "../src/arenas"
import "../src/syntax"
import "../src/text"
import "core:fmt"
import "core:strings"
import "core:time"

REPARSE :: Benchmark{"reparse 5,000 lines after a keystroke", Latency{2 * time.Millisecond, 2_000, reparse_after_keystroke}}

reparse_after_keystroke :: proc(recorder: ^Recorder) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	buffer: text.Buffer
	text.set_content(&buffer, real_code())
	fmt.assertf(len(buffer.lines) == LINE_COUNT + 1, "the benchmark file has %d lines", len(buffer.lines) - 1)
	cursor := strings.index(text.content(buffer), TYPED_AFTER) + len(TYPED_AFTER)

	for version := 0; next_sample(recorder); version += 1 {
		begin(recorder)
		if version % 2 == 0 {
			text.replace(&buffer, cursor, cursor, "x")
		} else {
			text.replace(&buffer, cursor, cursor + 1, "")
		}
		file := syntax.create_from_buffer(&pool, "bench.odin", version, buffer)
		recorder.is_failed ||= len(syntax.tree(file).decls) < 100
		syntax.release(file)
		end(recorder)
	}
}
