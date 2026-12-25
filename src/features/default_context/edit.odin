package default_context

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../sema"
import "../../syntax"
import "core:odin/tokenizer"
import "core:strings"

@(private)
insert_statement :: proc(ctx: ^request.Context, found: sema.Without_Context, statement: string, edits: ^[dynamic]lsp.Text_Edit) {
	if found.body.uses_do {
		keyword := do_before(ctx.file.text, found)
		append(edits, replacement(ctx, keyword, keyword + len("do"), strings.concatenate({"{ ", statement, ";"})))
		append(edits, replacement(ctx, found.body.end.offset, found.body.end.offset, " }"))
		return
	}
	code := ctx.file.text
	after := found.body.open.offset + 1
	line_end := end_of_line(code, after)
	newline := syntax.newline_of(ctx.file)
	indent := indent_inside(ctx.file, found)
	switch {
	case syntax.is_only_comment(code[after:line_end]):
		append(edits, replacement(ctx, line_end, line_end, strings.concatenate({newline, indent, statement})))
	case found.body.end.offset <= line_end:
		separator := "" if code[after] == ' ' else " "
		append(edits, replacement(ctx, after, after, strings.concatenate({" ", statement, ";", separator})))
	case:
		first := after
		for first < line_end && (code[first] == ' ' || code[first] == '\t') {
			first += 1
		}
		append(edits, replacement(ctx, after, first, strings.concatenate({newline, indent, statement, newline, indent})))
	}
}

@(private = "file")
replacement :: proc(ctx: ^request.Context, start, end: int, text: string) -> lsp.Text_Edit {
	return {request.range_of(ctx, ctx.file, start, end), text}
}

@(private = "file")
end_of_line :: proc(code: string, from: int) -> int {
	length := strings.index_any(code[from:], "\r\n")
	return len(code) if length < 0 else from + length
}

@(private = "file")
indent_inside :: proc(file: ^syntax.File, found: sema.Without_Context) -> string {
	code := file.text
	open := found.body.open.offset
	if len(found.body.stmts) > 0 {
		first := found.body.stmts[0].pos.offset
		line_start := strings.last_index_byte(code[:first], '\n') + 1
		if line_start > open {
			return refactor.indentation(code, line_start)
		}
	}
	line_start := strings.last_index_byte(code[:open], '\n') + 1
	return strings.concatenate({refactor.indentation(code, line_start), "\t"})
}

@(private = "file")
do_before :: proc(code: string, found: sema.Without_Context) -> (offset: int) {
	start := found.procedure.pos.offset
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code[start:found.body.pos.offset], "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	for {
		token := tokenizer.scan(&scanner)
		if token.kind == .EOF {
			return
		}
		if token.kind == .Do {
			offset = start + token.pos.offset
		}
	}
}
