package lsp

Hover :: struct {
	contents: Markup_Content,
	range:    Maybe(Range) `json:"range,omitempty"`,
}
