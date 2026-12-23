package using_actions

import "../../lsp"
import "../../request"
import "../../sema"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private)
make_names_explicit :: proc(ctx: ^request.Context, target: Using) -> lsp.Code_Action {
	action := lsp.Code_Action {
		title = "Replace 'using' with explicit names",
		kind  = lsp.REFACTOR_REWRITE,
	}
	edits, problem := edits_for_names(ctx, target)
	if problem != "" {
		action.disabled = lsp.Disabled_Reason{problem}
		return action
	}
	action.edit = edit_of(ctx, edits)
	return action
}

@(private = "file")
edits_for_names :: proc(ctx: ^request.Context, target: Using) -> (edits: []lsp.Text_Edit, problem: string) {
	code := ctx.file.text
	for expression in target.expressions {
		if !is_plain(expression) {
			return nil, fmt.tprintf("'%s' would run again for every name", code[expression.pos.offset:expression.end.offset])
		}
	}
	collected := make([dynamic]lsp.Text_Edit)
	append(&collected, removal_of(ctx, target))
	for exposed in sema.exposures_in(&ctx.resolver, ctx.file, target.declaration) {
		prefix := prefix_for(code, target, exposed.exposure)
		if prefix == "" {
			continue
		}
		if prefix == "_" {
			return nil, "the value has no name"
		}
		if exposed.is_hidden {
			return nil, fmt.tprintf("'%s' means something else where '%s' is used", prefix, exposed.name.name)
		}
		start := exposed.name.pos.offset
		append(&collected, lsp.Text_Edit{request.range_of(ctx, ctx.file, start, start), strings.concatenate({prefix, "."})})
	}
	return collected[:], ""
}

@(private = "file")
prefix_for :: proc(code: string, target: Using, exposure: sema.Exposure) -> string {
	for expression in target.expressions {
		if exposure.expression != nil && expression.pos.offset == exposure.expression.pos.offset {
			return code[expression.pos.offset:expression.end.offset]
		}
	}
	if exposure.variable != nil {
		for name in target.names {
			if exposure.variable.ident != nil && name.pos.offset == exposure.variable.ident.pos.offset {
				return exposure.variable.name
			}
		}
	}
	return ""
}

@(private = "file")
is_plain :: proc(expression: ^ast.Expr) -> bool {
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return true
	case ^ast.Selector_Expr:
		return is_plain(node.expr)
	case ^ast.Paren_Expr:
		return is_plain(node.expr)
	case ^ast.Deref_Expr:
		return is_plain(node.expr)
	}
	return false
}

@(private = "file")
removal_of :: proc(ctx: ^request.Context, target: Using) -> lsp.Text_Edit {
	code := ctx.file.text
	if len(target.expressions) == 0 {
		return {request.range_of(ctx, ctx.file, target.start, target.keyword_end), ""}
	}
	start, end := target.start, target.end
	for end < len(code) && (code[end] == ' ' || code[end] == '\t' || code[end] == ';') {
		end += 1
	}
	line_start := start
	for line_start > 0 && (code[line_start - 1] == ' ' || code[line_start - 1] == '\t') {
		line_start -= 1
	}
	is_alone := (line_start == 0 || code[line_start - 1] == '\n') && end < len(code) && (code[end] == '\n' || code[end] == '\r')
	if is_alone {
		start = line_start
		end += strings.index_byte(code[end:], '\n') + 1
	}
	return {request.range_of(ctx, ctx.file, start, end), ""}
}
