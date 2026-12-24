package request

import "../index"
import "../lsp"
import "../syntax"
import "../text"
import "core:odin/tokenizer"
import "core:strings"

import_name_of :: proc(imported: syntax.Import) -> string {
	if imported.alias != "" {
		return imported.alias
	}
	return index.import_name_of("", imported.path)
}

unused_imports :: proc(code, path: string, imported: []syntax.Import) -> []syntax.Import {
	Candidate :: struct {
		name:    string,
		is_used: bool,
	}
	candidates := make([]Candidate, len(imported), context.temp_allocator)
	open_count := 0
	for declared, i in imported {
		name := import_name_of(declared)
		is_kept := name == "" || name == "_" || declared.declaration.is_using || len(declared.declaration.attributes) > 0 || !declared.is_movable
		candidates[i] = {name, is_kept}
		open_count += 0 if is_kept else 1
	}

	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code, path, nil)
	previous: tokenizer.Token_Kind
	is_in_import := false
	current := tokenizer.scan(&scanner)
	for open_count > 0 && current.kind != .EOF {
		next := tokenizer.scan(&scanner)
		for next.kind == .Comment {
			next = tokenizer.scan(&scanner)
		}
		is_in_import = current.kind == .Import || is_in_import && current.kind == .Ident
		if current.kind == .Ident && !is_in_import && previous != .Period && next.kind != .Colon {
			for &candidate in candidates {
				if !candidate.is_used && candidate.name == current.text {
					candidate.is_used = true
					open_count -= 1
				}
			}
		}
		previous, current = current.kind, next
	}

	unused := make([dynamic]syntax.Import, 0, open_count)
	for candidate, i in candidates {
		if !candidate.is_used {
			append(&unused, imported[i])
		}
	}
	return unused[:]
}

remove_imports :: proc(ctx: ^Context, file: ^syntax.File, imported, unwanted: []syntax.Import) -> []lsp.Text_Edit {
	code, lines := file.text, file.lines
	spans := make([dynamic][2]int, 0, len(unwanted), context.temp_allocator)
	for candidate in unwanted {
		start := candidate.end_of_comment if keeps_comment(imported, unwanted, candidate) else candidate.start
		if count := len(spans); count > 0 && strings.trim_space(code[spans[count - 1][1]:start]) == "" {
			spans[count - 1][1] = candidate.end
		} else {
			append(&spans, [2]int{start, candidate.end})
		}
	}
	edits := make([]lsp.Text_Edit, len(spans))
	for span, i in spans {
		first_line, next_line := text.line_at(lines, span[0]), text.line_at(lines, span[1]) + 1
		if first_line == 0 || is_blank_line(file, first_line - 1) {
			for next_line < len(lines) - 1 && is_blank_line(file, next_line) {
				next_line += 1
			}
		}
		end := int(lines[next_line]) if next_line < len(lines) else len(code)
		edits[i].range = range_of(ctx, file, int(lines[first_line]), end)
	}
	return edits
}

@(private = "file")
keeps_comment :: proc(imported, unwanted: []syntax.Import, candidate: syntax.Import) -> bool {
	is_below := false
	for other in imported {
		if other.end_of_path == candidate.end_of_path {
			is_below = true
			continue
		}
		if !is_below {
			continue
		}
		if !syntax.follows_directly(other) {
			return false
		}
		if !contains_import(unwanted, other) {
			return true
		}
	}
	return false
}

@(private = "file")
contains_import :: proc(imports: []syntax.Import, wanted: syntax.Import) -> bool {
	for candidate in imports {
		if candidate.end_of_path == wanted.end_of_path {
			return true
		}
	}
	return false
}

@(private = "file")
is_blank_line :: proc(file: ^syntax.File, line: int) -> bool {
	start, end := text.line_span(file.text, file.lines, line)
	return strings.trim_space(file.text[start:end]) == ""
}
