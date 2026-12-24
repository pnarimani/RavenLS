package lsp

import "core:strings"

@(private)
write_semantic_tokens :: proc(output: ^strings.Builder, tokens: Semantic_Tokens) {
	strings.write_byte(output, '{')
	if tokens.result_id != "" {
		strings.write_string(output, `"resultId":`)
		write_text(output, tokens.result_id)
		strings.write_byte(output, ',')
	}
	write_token_data(output, tokens.data)
	strings.write_byte(output, '}')
}

@(private)
write_semantic_tokens_delta :: proc(output: ^strings.Builder, delta: Semantic_Tokens_Delta) {
	strings.write_string(output, `{"resultId":`)
	write_text(output, delta.result_id)
	strings.write_string(output, `,"edits":[`)
	for edit, i in delta.edits {
		strings.write_string(output, `{"start":` if i == 0 else `,{"start":`)
		write_number(output, u32(edit.start))
		strings.write_string(output, `,"deleteCount":`)
		write_number(output, u32(edit.delete_count))
		strings.write_byte(output, ',')
		write_token_data(output, edit.data)
		strings.write_byte(output, '}')
	}
	strings.write_string(output, `]}`)
}

@(private = "file")
write_token_data :: proc(output: ^strings.Builder, data: []u32) {
	strings.write_string(output, `"data":[`)
	for number, i in data {
		if i > 0 {
			strings.write_byte(output, ',')
		}
		write_number(output, number)
	}
	strings.write_byte(output, ']')
}
