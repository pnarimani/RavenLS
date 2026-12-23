package imports

import "../../lsp"
import "../../request"
import "../../syntax"
import "../../text"
import "core:odin/tokenizer"
import "core:strings"

@(private)
find_unused :: proc(ctx: ^request.Context, imported: []syntax.Import) -> []syntax.Import {
	if len(imported) == 0 || len(syntax.errors(ctx.file)) > 0 {
		return nil
	}
	Candidate :: struct {
		name:    string,
		is_used: bool,
	}
	candidates := make([]Candidate, len(imported), context.temp_allocator)
	open_count := 0
	for declared, i in imported {
		name := name_of(declared)
		is_kept := name == "" || name == "_" || declared.declaration.is_using || len(declared.declaration.attributes) > 0 || !declared.is_movable
		candidates[i] = {name, is_kept}
		open_count += 0 if is_kept else 1
	}

	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, ctx.file.text, ctx.file.path, nil)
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

@(private)
remove :: proc(ctx: ^request.Context, unwanted: []syntax.Import) -> []lsp.Text_Edit {
	code, lines := ctx.file.text, ctx.file.lines
	edits := make([dynamic]lsp.Text_Edit)
	for first := 0; first < len(unwanted); {
		last := first
		for last + 1 < len(unwanted) && strings.trim_space(code[unwanted[last].end:unwanted[last + 1].start]) == "" {
			last += 1
		}
		first_line := text.line_at(lines, unwanted[first].start)
		next_line := text.line_at(lines, unwanted[last].end) + 1
		first = last + 1
		if first_line == 0 || is_blank(ctx, first_line - 1) {
			for next_line < len(lines) && is_blank(ctx, next_line) && next_line < len(lines) - 1 {
				next_line += 1
			}
		}
		start := int(lines[first_line])
		end := int(lines[next_line]) if next_line < len(lines) else len(code)
		append(&edits, lsp.Text_Edit{range = request.range_of(ctx, ctx.file, start, end)})
	}
	return edits[:]
}

@(private)
is_blank :: proc(ctx: ^request.Context, line: int) -> bool {
	start, end := text.line_span(ctx.file.text, ctx.file.lines, line)
	return strings.trim_space(ctx.file.text[start:end]) == ""
}
