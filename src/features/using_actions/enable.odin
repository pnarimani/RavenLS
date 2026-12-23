package using_actions

import "../../lsp"
import "../../request"
import "../../syntax"
import "core:strings"

@(private = "file")
FEATURE_TAG :: "#+feature"

@(private = "file")
FEATURE_NAME :: "using-stmt"

@(private)
enable_using :: proc(ctx: ^request.Context, diagnostics: []lsp.Diagnostic) -> (action: lsp.Code_Action, is_needed: bool) {
	insertion := FEATURE_TAG + " " + FEATURE_NAME + "\n"
	at := 0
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
	action.diagnostics = solved(diagnostics)
	edits := make([]lsp.Text_Edit, 1)
	edits[0] = {request.range_of(ctx, ctx.file, at, at), insertion}
	action.edit = edit_of(ctx, edits)
	return action, true
}

@(private = "file")
solved :: proc(diagnostics: []lsp.Diagnostic) -> []lsp.Diagnostic {
	found := make([dynamic]lsp.Diagnostic)
	for diagnostic in diagnostics {
		if strings.contains(diagnostic.message, FEATURE_TAG + " " + FEATURE_NAME) || strings.has_prefix(diagnostic.message, "'using' has been disallowed") {
			append(&found, diagnostic)
		}
	}
	return found[:]
}

@(private)
edit_of :: proc(ctx: ^request.Context, edits: []lsp.Text_Edit) -> lsp.Workspace_Edit {
	changes := make(map[string][]lsp.Text_Edit)
	changes[ctx.file.uri] = edits
	return {changes = changes}
}
