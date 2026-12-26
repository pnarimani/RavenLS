package session

import "core:odin/tokenizer"
import "core:strings"

SHORTEST_STATEMENT :: 20
LONGEST_STATEMENT :: 70

Name :: struct {
	offset: int,
	text:   string,
}

Span :: struct {
	start, end: int,
}

names_in :: proc(code: string, count: int, allocator := context.allocator) -> []Name {
	names := make([dynamic]Name, context.temp_allocator)
	line := ""
	line_end := -1
	for token in tokens_of(code) {
		if token.pos.offset > line_end {
			start := strings.last_index_byte(code[:token.pos.offset], '\n') + 1
			length := strings.index_byte(code[start:], '\n')
			line_end = start + length if length >= 0 else len(code)
			line = code[start:line_end]
		}
		if token.kind == .Ident && token.text != "_" && is_in_procedure(code, line, token.pos.offset) {
			append(&names, Name{token.pos.offset, token.text})
		}
	}
	return spread(names[:], count, allocator)
}

statements_in :: proc(code: string, count: int, allocator := context.allocator) -> []Span {
	statements := make([dynamic]Span, context.temp_allocator)
	start := 0
	for start < len(code) {
		length := strings.index_byte(code[start:], '\n')
		end := start + length if length >= 0 else len(code)
		line := code[start:end]
		statement := strings.trim_left(line, "\t")
		uses_something := strings.contains_any(statement, ".(")
		is_whole := !strings.contains_any(statement, "{}`@#") && !strings.contains(statement, "//") && !strings.contains(statement, "::")
		ends_well := statement != "" && !strings.has_suffix(statement, ",") && !strings.has_suffix(statement, "(") && !strings.has_suffix(statement, ":")
		if uses_something && is_whole && ends_well && len(statement) >= SHORTEST_STATEMENT && len(statement) <= LONGEST_STATEMENT && is_in_procedure(code, line, start) {
			append(&statements, Span{end - len(statement), end})
		}
		start = end + 1
	}
	return spread(statements[:], count, allocator)
}

offered_words :: proc(line: string, allocator := context.allocator) -> []Span {
	tokens := tokens_of(line)
	declared_until := 0
	depth := 0
	for token in tokens {
		#partial switch token.kind {
		case .Open_Paren, .Open_Bracket:
			depth += 1
		case .Close_Paren, .Close_Bracket:
			depth -= 1
		case .Colon:
			if depth == 0 {
				declared_until = token.pos.offset
			}
		}
	}
	words := make([dynamic]Span, allocator)
	for token in tokens {
		if token.kind != .Ident || token.pos.offset < declared_until {
			continue
		}
		switch token.text {
		case "_", "nil", "true", "false":
		case:
			append(&words, Span{token.pos.offset, token.pos.offset + len(token.text)})
		}
	}
	return words[:]
}

@(private = "file")
is_in_procedure :: proc(code, line: string, offset: int) -> bool {
	if !strings.has_prefix(line, "\t") {
		return false
	}
	before := code[:offset]
	for {
		start := strings.last_index_byte(before, '\n')
		if start < 0 {
			return false
		}
		opening := before[start + 1:]
		if opening != "" && opening[0] != '\t' && opening[0] != ' ' && opening[0] != '\r' {
			return strings.contains(opening, ":: proc") && strings.contains(opening, "{")
		}
		before = before[:start]
	}
}

@(private = "file")
tokens_of :: proc(code: string) -> []tokenizer.Token {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code, "", proc(pos: tokenizer.Pos, format: string, arguments: ..any) {})
	tokens := make([dynamic]tokenizer.Token, context.temp_allocator)
	for {
		token := tokenizer.scan(&scanner)
		if token.kind == .EOF {
			return tokens[:]
		}
		append(&tokens, token)
	}
}

@(private = "file")
spread :: proc(all: []$T, count: int, allocator := context.allocator) -> []T {
	if len(all) <= count {
		chosen := make([]T, len(all), allocator)
		copy(chosen, all)
		return chosen
	}
	chosen := make([]T, count, allocator)
	for &each, i in chosen {
		each = all[(2 * i + 1) * len(all) / (2 * count)]
	}
	return chosen
}
