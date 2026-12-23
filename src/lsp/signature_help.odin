package lsp

Signature_Help :: struct {
	signatures:       []Signature_Information,
	active_signature: int `json:"activeSignature"`,
	active_parameter: Maybe(int) `json:"activeParameter,omitempty"`,
}

Signature_Information :: struct {
	label:            string,
	documentation:    Maybe(Markup_Content) `json:"documentation,omitempty"`,
	parameters:       []Parameter_Information `json:"parameters,omitempty"`,
	active_parameter: Maybe(int) `json:"activeParameter,omitempty"`,
}

Parameter_Information :: struct {
	label: [2]u32,
}
