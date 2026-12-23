package unit_tests

import "../../src/lsp"
import "core:encoding/json"
import "core:testing"

@(test)
texts_of_completions_survive_the_way_to_the_client :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for text in ([]string{"plain", "\"", "\\", "a\"b\\c", "import \"core:fmt\"\n", "\tone\r\n\n\"two\"", "\"\"", "\n", "\b\f\x01\x1f", "\x7f", "grün", "\"é\"\n", "日本\n\"", "a/b", "</script>"}) {
		message := lsp.encode_result(i64(1), lsp.Completion_List{items = {{label = text, insert_text = text}}})
		answer: struct {
			result: struct {
				items: []struct {
					label:       string,
					insert_text: string `json:"insertText"`,
				},
			},
		}
		testing.expect_value(t, json.unmarshal_string(message[json_start(message):], &answer), nil)
		if testing.expect_value(t, len(answer.result.items), 1) {
			testing.expect_value(t, answer.result.items[0].label, text)
			testing.expect_value(t, answer.result.items[0].insert_text, text)
		}
	}
}

@(private = "file")
json_start :: proc(message: string) -> int {
	for character, i in message {
		if character == '{' {
			return i
		}
	}
	return len(message)
}

@(test)
the_best_completions_stay_in_a_list_that_is_too_long :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expect_best :: proc(t: ^testing.T, orders, best: []string, loc := #caller_location) {
		items := make([]lsp.Completion_Item, len(orders))
		for order, i in orders {
			items[i] = {label = order, sort_text = order}
		}
		list := lsp.Completion_List{items = items}
		lsp.cap_completions(&list, len(best))
		testing.expect(t, list.is_incomplete, loc = loc)
		for item, i in list.items {
			testing.expect_value(t, item.label, best[i], loc = loc)
		}
	}
	expect_best(t, {"b", "c", "a"}, {"a", "b"})
	expect_best(t, {"name_b", "name_a", "name"}, {"name", "name_a"})
	expect_best(t, {"name_1234567890b", "name_1234567890a", "name_12345678", "name_0"}, {"name_0", "name_12345678", "name_1234567890a"})
	expect_best(t, {"é", "z", "\x7f", "a"}, {"a", "z", "\x7f"})
	expect_best(t, {"ab", "a", "b", "abc"}, {"a", "ab", "abc"})
}

@(test)
equal_completions_keep_their_order :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	list := lsp.Completion_List {
		items = {{label = "first", sort_text = "same"}, {label = "second", sort_text = "same"}, {label = "third", sort_text = "same"}},
	}
	lsp.cap_completions(&list, 2)
	testing.expect_value(t, list.items[0].label, "first")
	testing.expect_value(t, list.items[1].label, "second")
}
