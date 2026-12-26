package hover

import "../../documentation"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../trace"
import "core:odin/ast"
import "core:os"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.hover_provider = true
	},
}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/hover", explain, follows = .Cursor)}

@(private)
Subject :: struct {
	ctx:    ^request.Context,
	offset: int,
	path:   []^ast.Node,
	symbol: ^sema.Symbol,
	call:   sema.Call,
}

@(private = "file")
explain :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Hover) {
	trace.zone("hover: explain")
	subject := Subject {
		ctx    = ctx,
		offset = request.offset_at(ctx, params.position),
	}
	subject.path = syntax.path_at(ctx.file, subject.offset)
	subject.symbol = sema.symbol_at(&ctx.resolver, ctx.file, subject.offset)
	sheet: Sheet
	if subject.symbol != nil {
		explain_symbol(&sheet, &subject)
	} else if !explain_package_clause(&sheet, &subject) && !explain_config(&sheet, &subject) && !explain_word(&sheet, &subject) {
		explain_expression(&sheet, &subject)
	}
	if len(sheet.code) == 0 && len(sheet.facts) == 0 {
		return nil
	}
	return lsp.Hover{contents = render(sheet, documentation.preferred_markup(ctx.client.capabilities.text_document.hover.content_format))}
}

@(private = "file")
explain_package_clause :: proc(sheet: ^Sheet, subject: ^Subject) -> bool {
	session := &subject.ctx.resolver
	tree := syntax.tree(subject.ctx.file)
	start := tree.pkg_token.pos.offset
	if tree.pkg_name == "" || subject.offset < start || tree.pkg_decl == nil || subject.offset > tree.pkg_decl.end.offset {
		return false
	}
	append(&sheet.code, strings.concatenate({"package ", tree.pkg_name}))
	sheet.text = documentation.comment_of_package(session, sema.package_in(session, os.dir(subject.ctx.file.path)))
	return true
}
