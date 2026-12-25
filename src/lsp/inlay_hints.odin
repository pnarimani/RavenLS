package lsp

import "../text"

Inlay_Hint_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	range:         Range,
}

Inlay_Hint_Kind :: enum {
	Type      = 1,
	Parameter = 2,
}

Inlay_Hint :: struct {
	position:      Position,
	label:         []Inlay_Hint_Label_Part,
	kind:          Maybe(Inlay_Hint_Kind) `json:"kind,omitempty"`,
	text_edits:    []text.Edit `json:"textEdits,omitempty"`,
	tooltip:       string `json:"tooltip,omitempty"`,
	padding_left:  Maybe(bool) `json:"paddingLeft,omitempty"`,
	padding_right: Maybe(bool) `json:"paddingRight,omitempty"`,
}

Inlay_Hint_Label_Part :: struct {
	value:    string,
	location: Maybe(Location) `json:"location,omitempty"`,
}
