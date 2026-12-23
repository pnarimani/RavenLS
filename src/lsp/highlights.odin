package lsp

Document_Highlight_Kind :: enum {
	Text  = 1,
	Read  = 2,
	Write = 3,
}

Document_Highlight :: struct {
	range: Range,
	kind:  Document_Highlight_Kind,
}
