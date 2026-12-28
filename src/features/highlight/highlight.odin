package highlight

import "../../lsp"
import "../../request"
import "../../sema"
import "../../usages"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.document_highlight_provider = true
	},
}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/documentHighlight", find_highlights, follows = .Cursor, replaces = true)}

@(private = "file")
Answer :: struct {
	ctx:        ^request.Context,
	subject:    ^usages.Subject,
	highlights: [dynamic]lsp.Document_Highlight,
}

@(private = "file")
find_highlights :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Document_Highlight {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	search.uses_one_target = true
	subject, is_found := usages.subject_at(&search, ctx.file, request.offset_at(ctx, params.position), .Name)
	if !is_found {
		return nil
	}
	answer := Answer{ctx, &subject, make([dynamic]lsp.Document_Highlight)}
	usages.visit_in_file(&search, &subject, ctx.file, &answer, add_highlight)
	return answer.highlights[:]
}

@(private = "file")
add_highlight :: proc(usage: ^usages.Usage, answer: ^Answer) {
	start := usage.start
	if usage.role == .Declaration && answer.subject.kind == .Import {
		start += strings.last_index(usage.file.text[usage.start:usage.end], answer.subject.name)
	}
	range := request.range_of(answer.ctx, usage.file, start, start + len(answer.subject.name))
	append(&answer.highlights, lsp.Document_Highlight{range, kind_of(usage, answer.subject)})
}

@(private = "file")
kind_of :: proc(usage: ^usages.Usage, subject: ^usages.Subject) -> lsp.Document_Highlight_Kind {
	if !is_value(subject.kind) || .Enum_Value in subject.flags {
		return .Text
	}
	#partial switch usage.role {
	case .Declaration, .Write, .Read_Write, .Address, .Field_Name, .Argument_Name:
		return .Write
	}
	return .Read
}

@(private = "file")
is_value :: proc(kind: sema.Symbol_Kind) -> bool {
	#partial switch kind {
	case .Variable, .Parameter, .Field, .Constant:
		return true
	}
	return false
}
