package lsp

import "core:encoding/json"

QUICK_FIX :: "quickfix"
REFACTOR :: "refactor"
REFACTOR_EXTRACT :: "refactor.extract"
REFACTOR_INLINE :: "refactor.inline"
REFACTOR_REWRITE :: "refactor.rewrite"
SOURCE_ORGANIZE_IMPORTS :: "source.organizeImports"
SOURCE_REMOVE_UNUSED_IMPORTS :: "source.removeUnusedImports"

Code_Action_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	range:         Range,
	ctx:           struct {
		diagnostics: []Diagnostic,
		only:        []string,
	} `json:"context"`,
}

Code_Action :: struct {
	title:        string,
	kind:         string `json:"kind,omitempty"`,
	diagnostics:  []Diagnostic `json:"diagnostics,omitempty"`,
	is_preferred: bool `json:"isPreferred"`,
	disabled:     Maybe(Disabled_Reason) `json:"disabled,omitempty"`,
	edit:         Maybe(Workspace_Edit) `json:"edit,omitempty"`,
	command:      Maybe(Command) `json:"command,omitempty"`,
	data:         json.Value `json:"data,omitempty"`,
}

Disabled_Reason :: struct {
	reason: string,
}
