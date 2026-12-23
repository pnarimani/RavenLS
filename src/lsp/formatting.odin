package lsp

Formatting_Options :: struct {
	tab_size:      int `json:"tabSize"`,
	insert_spaces: bool `json:"insertSpaces"`,
}

Document_Formatting_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	options:       Formatting_Options,
}
