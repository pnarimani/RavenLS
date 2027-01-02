package lsp

Reference_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
	ctx:           struct {
		include_declaration: bool `json:"includeDeclaration"`,
	} `json:"context"`,
	partial_result_token: Request_Id `json:"partialResultToken,omitempty"`,
}

Implementation_Params :: struct {
	text_document:        Text_Document_Identifier `json:"textDocument"`,
	position:             Position,
	partial_result_token: Request_Id `json:"partialResultToken,omitempty"`,
}

PROGRESS :: "$/progress"

Partial_Locations :: struct {
	token: Request_Id,
	value: []Location,
}
