package lsp

import "core:encoding/json"

Text_Document_Edit :: struct {
	text_document: struct {
		uri:     string,
		version: Maybe(int),
	} `json:"textDocument"`,
	edits:         []Text_Edit,
}

Workspace_Edit :: struct {
	changes:          map[string][]Text_Edit `json:"changes,omitempty"`,
	document_changes: []Text_Document_Edit `json:"documentChanges,omitempty"`,
}

Command :: struct {
	title:     string,
	command:   string,
	arguments: []json.Value `json:"arguments,omitempty"`,
}

Execute_Command_Params :: struct {
	command:   string,
	arguments: []json.Value `json:"arguments,omitempty"`,
}
