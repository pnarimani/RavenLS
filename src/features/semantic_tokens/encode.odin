package semantic_tokens

import "../../lsp"
import "../../request"
import "../../text"

@(private)
NUMBERS_PER_TOKEN :: 5

@(private)
encode :: proc(ctx: ^request.Context, legend: Legend, tokens: []Token) -> []u32 {
	data := make([dynamic]u32, 0, len(tokens) * NUMBERS_PER_TOKEN)
	code, lines, encoding := ctx.file.text, ctx.file.lines, ctx.client.encoding
	line, offset, written_to := 0, 0, 0
	column, written_column := u32(0), u32(0)
	previous_line := 0
	for token in tokens {
		type := legend.type_of[token.kind]
		if type < 0 || token.start < written_to {
			continue
		}
		for line + 1 < len(lines) && int(lines[line + 1]) <= token.start {
			line += 1
		}
		if int(lines[line]) > offset {
			offset, column = int(lines[line]), 0
		}
		column += text.length_in(code[offset:token.start], encoding)
		offset = token.start
		modifiers: u32
		for modifier in token.modifiers {
			modifiers |= legend.modifier_bit[modifier]
		}
		start_column := column
		if line == previous_line && len(data) > 0 {
			start_column = column - written_column
		}
		append(&data, u32(line - previous_line), start_column, text.length_in(code[token.start:token.end], encoding), u32(type), modifiers)
		previous_line, written_column, written_to = line, column, token.end
	}
	return data[:]
}

@(private)
edits_between :: proc(previous, current: []u32) -> []lsp.Semantic_Tokens_Edit {
	shorter := min(len(previous), len(current))
	same_at_start := 0
	for same_at_start < shorter && previous[same_at_start] == current[same_at_start] {
		same_at_start += 1
	}
	same_at_start -= same_at_start % NUMBERS_PER_TOKEN
	same_at_end := 0
	for same_at_end < shorter - same_at_start && previous[len(previous) - same_at_end - 1] == current[len(current) - same_at_end - 1] {
		same_at_end += 1
	}
	same_at_end -= same_at_end % NUMBERS_PER_TOKEN
	deleted := len(previous) - same_at_start - same_at_end
	inserted := current[same_at_start:len(current) - same_at_end]
	if deleted == 0 && len(inserted) == 0 {
		return {}
	}
	edits := make([]lsp.Semantic_Tokens_Edit, 1)
	edits[0] = {same_at_start, deleted, inserted}
	return edits
}
