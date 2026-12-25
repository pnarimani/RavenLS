package format

import "core:odin/tokenizer"
import "core:slice"
import "core:strings"

Range :: struct {
	start, end: int,
}

TURN_OFF :: "ravenls: format off"
TURN_ON :: "ravenls: format on"

@(private)
lock_regions :: proc(state: ^State, selection: Maybe(Range), error_offsets: []int) {
	if chosen, has_selection := selection.?; has_selection {
		for &token in state.tokens {
			token.is_locked = int(token.start) < chosen.start || int(token.start) >= chosen.end && token.kind != .EOF
		}
		state.tokens[len(state.tokens) - 1].is_locked = chosen.end < len(state.code)
	}
	lock_marked_regions(state)
	if len(error_offsets) > 0 {
		lock_broken_chunks(state, error_offsets)
	}
}

@(private)
Care :: enum u8 {
	Words,
	Whole,
}

@(private)
Careful_Part :: struct {
	range: Range,
	care:  Care,
}

@(private)
mark_careful_parts :: proc(state: ^State, parts: []Careful_Part) {
	for part in parts {
		first, _ := slice.binary_search_by(state.tokens, part.range.start, proc(token: Token, offset: int) -> slice.Ordering {
			return slice.cmp(int(token.start), offset)
		})
		for &token in state.tokens[first:] {
			if int(token.start) >= part.range.end {
				break
			}
			token.keeps_words = true
			token.is_locked ||= part.care == .Whole
		}
	}
}

@(private = "file")
lock_marked_regions :: proc(state: ^State) {
	is_off := false
	for &token in state.tokens {
		if token.kind == .Comment && !is_off {
			is_off = has_mark(state.code[token.start:token.end], TURN_OFF)
		}
		token.is_locked ||= is_off
		if token.kind == .Comment && is_off {
			is_off = !has_mark(state.code[token.start:token.end], TURN_ON)
		}
	}
}

@(private = "file")
has_mark :: proc(comment, mark: string) -> bool {
	text := strings.trim_prefix(strings.trim_prefix(comment, "//"), "/*")
	return strings.trim_space(strings.trim_suffix(text, "*/")) == mark
}

@(private = "file")
lock_broken_chunks :: proc(state: ^State, error_offsets: []int) {
	offsets := slice.clone(error_offsets)
	slice.sort(offsets)
	next_error := 0
	for start := 0; start < len(state.tokens); {
		end := start + 1
		for end < len(state.tokens) && !starts_chunk(state.code, state.tokens, end) {
			end += 1
		}
		chunk := state.tokens[start:end]
		chunk[0].starts_chunk = true
		end_offset := int(state.tokens[end].start) if end < len(state.tokens) else max(int)
		has_error := next_error < len(offsets) && offsets[next_error] < end_offset
		for next_error < len(offsets) && offsets[next_error] < end_offset {
			next_error += 1
		}
		if has_error || !is_balanced(chunk) {
			for &token in chunk {
				token.is_locked = true
			}
		}
		start = end
	}
}

@(private)
starts_chunk :: proc(code: string, tokens: []Token, index: int) -> bool {
	token := tokens[index]
	before := tokens[index - 1]
	if token.line_breaks == 0 || code[token.start - 1] != '\n' {
		return false
	}
	#partial switch token.kind {
	case .Comment, .Ident, .At, .Hash, .Foreign, .Import, .Package, .When:
		return before.kind == .Comment || before.ends_statement || before.kind == .Semicolon
	}
	return false
}

@(private = "file")
is_balanced :: proc(chunk: []Token) -> bool {
	openers := make([dynamic]tokenizer.Token_Kind, 0, 16)
	for token in chunk {
		#partial switch token.kind {
		case .Open_Brace, .Open_Paren, .Open_Bracket:
			append(&openers, token.kind)
		case .Close_Brace, .Close_Paren, .Close_Bracket:
			opener, any_open := pop_safe(&openers)
			if !any_open || opener != opener_of(token.kind) {
				return false
			}
		}
	}
	return len(openers) == 0
}

@(private)
opener_of :: proc(closer: tokenizer.Token_Kind) -> tokenizer.Token_Kind {
	#partial switch closer {
	case .Close_Paren:
		return .Open_Paren
	case .Close_Bracket:
		return .Open_Bracket
	}
	return .Open_Brace
}

@(private)
whole_lines :: proc(code: string, selection: Range) -> Range {
	start := strings.last_index_byte(code[:selection.start], '\n') + 1
	last := selection.end
	if last > selection.start && code[last - 1] == '\n' {
		last -= 1
	}
	length := strings.index_byte(code[last:], '\n')
	return {start, last + length + 1 if length >= 0 else len(code)}
}
