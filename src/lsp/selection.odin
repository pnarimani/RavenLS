package lsp

Selection_Range_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	positions:     []Position,
}

Selection_Range :: struct {
	range:  Range,
	parent: ^Selection_Range `json:"parent,omitempty"`,
}
