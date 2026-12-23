package lsp

import "core:strings"

@(private)
write_document_symbols :: proc(output: ^strings.Builder, symbols: []Document_Symbol) {
	strings.write_byte(output, '[')
	for symbol, i in symbols {
		strings.write_string(output, `{"name":` if i == 0 else `,{"name":`)
		write_text(output, symbol.name)
		write_optional_text(output, `,"detail":`, symbol.detail)
		strings.write_string(output, `,"kind":`)
		write_number(output, u32(symbol.kind))
		for tag, number in symbol.tags {
			strings.write_string(output, `,"tags":[` if number == 0 else `,`)
			write_number(output, u32(tag))
		}
		strings.write_string(output, `],"range":` if len(symbol.tags) > 0 else `,"range":`)
		write_range(output, symbol.range)
		strings.write_string(output, `,"selectionRange":`)
		write_range(output, symbol.selection_range)
		if len(symbol.children) > 0 {
			strings.write_string(output, `,"children":`)
			write_document_symbols(output, symbol.children)
		}
		strings.write_byte(output, '}')
	}
	strings.write_byte(output, ']')
}

@(private)
write_folding_ranges :: proc(output: ^strings.Builder, folds: []Folding_Range) {
	strings.write_byte(output, '[')
	for fold, i in folds {
		strings.write_string(output, `{"startLine":` if i == 0 else `,{"startLine":`)
		write_number(output, fold.start_line)
		if character, is_exact := fold.start_character.?; is_exact {
			strings.write_string(output, `,"startCharacter":`)
			write_number(output, character)
		}
		strings.write_string(output, `,"endLine":`)
		write_number(output, fold.end_line)
		if character, is_exact := fold.end_character.?; is_exact {
			strings.write_string(output, `,"endCharacter":`)
			write_number(output, character)
		}
		write_optional_text(output, `,"kind":`, fold.kind)
		strings.write_byte(output, '}')
	}
	strings.write_byte(output, ']')
}

@(private)
write_selection_ranges :: proc(output: ^strings.Builder, selections: []Selection_Range) {
	strings.write_byte(output, '[')
	for &selection, i in selections {
		if i > 0 {
			strings.write_byte(output, ',')
		}
		depth := 0
		for current := &selection; current != nil; current = current.parent {
			strings.write_string(output, `{"range":` if depth == 0 else `,"parent":{"range":`)
			write_range(output, current.range)
			depth += 1
		}
		for _ in 0 ..< depth {
			strings.write_byte(output, '}')
		}
	}
	strings.write_byte(output, ']')
}
