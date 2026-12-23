package lsp

Formatting_Options :: struct {
	tab_size:      int `json:"tabSize"`,
	insert_spaces: bool `json:"insertSpaces"`,
}

Document_Formatting_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	options:       Formatting_Options,
}

Document_Range_Formatting_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	range:         Range,
	options:       Formatting_Options,
}

Document_On_Type_Formatting_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
	character:     string `json:"ch"`,
	options:       Formatting_Options,
}
