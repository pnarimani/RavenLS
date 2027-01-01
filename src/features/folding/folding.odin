package folding

import "../../lsp"
import "../../request"
import "../../text"
import "core:slice"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.folding_range_provider = true
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/foldingRange", fold, replaces = true)}

@(private)
fold :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []lsp.Folding_Range {
	folds := find_folds(ctx.file.text)
	if ctx.client.capabilities.text_document.folding_range.line_folding_only {
		return folds_of_lines(ctx, folds)
	}
	return folds_of_characters(ctx, folds)
}

@(private)
KINDS := [Kind]string {
	.Bracket = "",
	.Body    = "",
	.Comment = lsp.FOLD_COMMENT,
	.Imports = lsp.FOLD_IMPORTS,
}

@(private)
folds_of_lines :: proc(ctx: ^request.Context, folds: []Fold) -> []lsp.Folding_Range {
	lines := ctx.file.lines
	ranges := make([dynamic]lsp.Folding_Range, 0, len(folds))
	for fold in folds {
		first, last := text.line_at(lines, fold.start), text.line_at(lines, fold.end)
		if fold.kind == .Bracket {
			last -= 1
		}
		if last > first {
			append(&ranges, lsp.Folding_Range{start_line = u32(first), end_line = u32(last), kind = KINDS[fold.kind]})
		}
	}
	slice.sort_by(ranges[:], proc(a, b: lsp.Folding_Range) -> bool {
		return a.start_line < b.start_line || a.start_line == b.start_line && a.end_line > b.end_line
	})
	kept := 0
	for range in ranges {
		if kept == 0 || ranges[kept - 1].start_line != range.start_line {
			ranges[kept] = range
			kept += 1
		}
	}
	return ranges[:kept]
}

@(private)
folds_of_characters :: proc(ctx: ^request.Context, folds: []Fold) -> []lsp.Folding_Range {
	ranges := make([dynamic]lsp.Folding_Range, 0, len(folds))
	for fold in folds {
		if fold.end <= fold.start || strings.index_byte(ctx.file.text[fold.start:fold.end], '\n') < 0 {
			continue
		}
		range := request.range_of(ctx, ctx.file, fold.start, fold.end)
		append(&ranges, lsp.Folding_Range{range.start.line, range.start.character, range.end.line, range.end.character, KINDS[fold.kind]})
	}
	slice.sort_by(ranges[:], proc(a, b: lsp.Folding_Range) -> bool {
		return a.start_line < b.start_line || a.start_line == b.start_line && a.end_line > b.end_line
	})
	return ranges[:]
}
