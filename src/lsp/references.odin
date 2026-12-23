package lsp

Reference_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
	ctx:           struct {
		include_declaration: bool `json:"includeDeclaration"`,
	} `json:"context"`,
}
