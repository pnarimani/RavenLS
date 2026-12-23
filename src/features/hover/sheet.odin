package hover

import "../../documentation"
import "../../lsp"
import "core:strings"

@(private)
Sheet :: struct {
	code: string,
	text: string,
}

@(private)
render :: proc(sheet: Sheet, markup: string) -> lsp.Markup_Content {
	is_markdown := markup == lsp.MARKDOWN
	b := strings.builder_make()
	if sheet.code != "" {
		strings.write_string(&b, "```odin\n" if is_markdown else "")
		strings.write_string(&b, sheet.code)
		strings.write_string(&b, "\n```" if is_markdown else "")
	}
	if sheet.text != "" {
		strings.write_string(&b, "\n\n---\n\n" if is_markdown else "\n\n")
		strings.write_string(&b, documentation.render(sheet.text, markup))
	}
	return {markup, strings.to_string(b)}
}
