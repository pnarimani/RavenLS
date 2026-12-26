package hover

import "../../documentation"
import "../../lsp"
import "../../trace"
import "core:fmt"
import "core:strings"

@(private)
Sheet :: struct {
	code:  [dynamic]string,
	facts: [dynamic]string,
	text:  string,
}

@(private)
add_fact :: proc(sheet: ^Sheet, format: string, arguments: ..any) {
	append(&sheet.facts, fmt.aprintf(format, ..arguments))
}

@(private)
render :: proc(sheet: Sheet, markup: string) -> lsp.Markup_Content {
	trace.zone("hover: render")
	is_markdown := markup == lsp.MARKDOWN
	b := strings.builder_make()
	if len(sheet.code) > 0 {
		strings.write_string(&b, "```odin\n" if is_markdown else "")
		for code, i in sheet.code {
			strings.write_string(&b, "\n" if i > 0 else "")
			strings.write_string(&b, code)
		}
		strings.write_string(&b, "\n```" if is_markdown else "")
	}
	for fact in sheet.facts {
		strings.write_string(&b, "\n\n" if strings.builder_len(b) > 0 else "")
		if is_markdown {
			strings.write_string(&b, fact)
		} else {
			plain, _ := strings.remove_all(fact, "`", context.temp_allocator)
			strings.write_string(&b, plain)
		}
	}
	if sheet.text != "" {
		if strings.builder_len(b) > 0 {
			strings.write_string(&b, "\n\n---\n\n" if is_markdown else "\n\n")
		}
		strings.write_string(&b, documentation.render(sheet.text, markup))
	}
	return {markup, strings.to_string(b)}
}
