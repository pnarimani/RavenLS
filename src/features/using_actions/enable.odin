package using_actions

import "../../lsp"
import "../../request"
import "../../syntax"
import "core:strings"

@(private = "file")
FEATURE_TAG :: "#+feature"

@(private = "file")
FEATURE_NAME :: "using-stmt"

@(private = "file")
BYTE_ORDER_MARK :: "\ufeff"

@(private = "file")
DISALLOWED :: "'using' has been disallowed"

@(private)
enable_using :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> (action: lsp.Code_Action, is_needed: bool) {
	text := ctx.file.text
	first_line, _, _ := strings.partition(text, "\n")
	insertion := FEATURE_TAG + " " + FEATURE_NAME + "\r\n" if strings.has_suffix(first_line, "\r") else FEATURE_TAG + " " + FEATURE_NAME + "\n"
	at := len(BYTE_ORDER_MARK) if strings.has_prefix(text, BYTE_ORDER_MARK) else 0
	for tag in syntax.tree(ctx.file).tags {
		words := strings.fields(tag.text)
		if len(words) == 0 || words[0] != FEATURE_TAG {
			continue
		}
		for word in words[1:] {
			if word == FEATURE_NAME {
				return
			}
		}
		insertion = " " + FEATURE_NAME
		at = tag.pos.offset + len(strings.trim_right_space(tag.text))
	}
	action.title = "Enable 'using' statements in this file"
	action.kind = lsp.QUICK_FIX
	action.is_preferred = true
	action.diagnostics = request.find_solved(ctx, params, DISALLOWED, 0, len(ctx.file.text))
	edits := make([]lsp.Text_Edit, 1)
	edits[0] = {request.range_of(ctx, ctx.file, at, at), insertion}
	action.edit = edit_of(ctx, edits)
	return action, true
}

@(private)
edit_of :: proc(ctx: ^request.Context, edits: []lsp.Text_Edit) -> lsp.Workspace_Edit {
	changes := make(map[string][]lsp.Text_Edit)
	changes[ctx.file.uri] = edits
	return {changes = changes}
}
