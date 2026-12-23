package bench

import "../src/lsp"
import "core:fmt"
import "core:mem/virtual"
import "core:time"

COMPLETION :: Benchmark{"rank and write 5,000 completions", Latency{3 * time.Millisecond, 2_000, write_completions}}
OFFERED_COMPLETIONS :: 5_000

write_completions :: proc(recorder: ^Recorder) {
	offered := make([]lsp.Completion_Item, OFFERED_COMPLETIONS)
	for &item, i in offered {
		name := fmt.aprintf("procedure_name_%d", i * 7919 % OFFERED_COMPLETIONS)
		item = {
			label = name,
			kind = .Function,
			detail = "proc(player: ^Player, amount: int) -> (health: int, ok: bool)",
			documentation = lsp.Markup_Content{lsp.MARKDOWN, "Adds health to the player and returns what they have."},
			sort_text = fmt.aprintf("2%s", name),
			insert_text_format = .Snippet,
			text_edit = lsp.Text_Edit{{{1200, 8}, {1200, 14}}, fmt.aprintf("%s($1)", name)},
			additional_text_edits = {{{{2, 0}, {2, 0}}, "import \"core:strings\"\n"}},
		}
	}
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	for next_sample(recorder) {
		begin(recorder)
		list := lsp.Completion_List {
			items = offered,
		}
		lsp.cap_completions(&list)
		message := lsp.encode_result(i64(1), list)
		end(recorder)
		recorder.is_failed ||= len(list.items) != lsp.MAX_COMPLETIONS || len(message) < 100 * lsp.MAX_COMPLETIONS
		virtual.arena_free_all(&arena)
	}
}
