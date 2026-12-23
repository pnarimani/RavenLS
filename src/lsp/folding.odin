package lsp

FOLD_COMMENT :: "comment"
FOLD_IMPORTS :: "imports"

Folding_Range :: struct {
	start_line:      u32 `json:"startLine"`,
	start_character: Maybe(u32) `json:"startCharacter,omitempty"`,
	end_line:        u32 `json:"endLine"`,
	end_character:   Maybe(u32) `json:"endCharacter,omitempty"`,
	kind:            string `json:"kind,omitempty"`,
}
