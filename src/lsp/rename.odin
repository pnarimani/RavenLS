package lsp

Rename_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
	new_name:      string `json:"newName"`,
}

Prepared_Rename :: struct {
	range:       Range,
	placeholder: string,
}
