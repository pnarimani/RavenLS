package lsp

Semantic_Tokens_Delta_Params :: struct {
	text_document:      Text_Document_Identifier `json:"textDocument"`,
	previous_result_id: string `json:"previousResultId"`,
}

Semantic_Tokens_Range_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	range:         Range,
}

Semantic_Tokens :: struct {
	result_id: string `json:"resultId,omitempty"`,
	data:      []u32,
}

Semantic_Tokens_Edit :: struct {
	start:        int,
	delete_count: int `json:"deleteCount"`,
	data:         []u32,
}

Semantic_Tokens_Delta :: struct {
	result_id: string `json:"resultId"`,
	edits:     []Semantic_Tokens_Edit,
}

Semantic_Tokens_Answer :: union {
	Semantic_Tokens,
	Semantic_Tokens_Delta,
}

Semantic_Tokens_Client :: struct {
	requests:        struct {
		range: Flag_Or_Options,
		full:  Flag_Or_Options,
	},
	token_types:     []string `json:"tokenTypes"`,
	token_modifiers: []string `json:"tokenModifiers"`,
}
