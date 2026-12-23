package lsp

import "../text"

Position :: text.Position
Range :: text.Range
Text_Edit :: text.Edit

Location :: struct {
	uri:   string,
	range: Range,
}

Text_Document_Identifier :: struct {
	uri: string,
}

Versioned_Text_Document_Identifier :: struct {
	uri:     string,
	version: int,
}

Text_Document_Item :: struct {
	uri:         string,
	language_id: string `json:"languageId"`,
	version:     int,
	text:        string,
}

Text_Document_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
}

Text_Document_Position_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
}

Did_Open_Params :: struct {
	text_document: Text_Document_Item `json:"textDocument"`,
}

Content_Change :: struct {
	range: Maybe(Range) `json:"range,omitempty"`,
	text:  string,
}

Did_Change_Params :: struct {
	text_document:   Versioned_Text_Document_Identifier `json:"textDocument"`,
	content_changes: []Content_Change `json:"contentChanges"`,
}

File_Change_Type :: enum {
	Created = 1,
	Changed = 2,
	Deleted = 3,
}

File_Event :: struct {
	uri:  string,
	type: File_Change_Type,
}

Did_Change_Watched_Files_Params :: struct {
	changes: []File_Event,
}

Diagnostic_Severity :: enum {
	Error       = 1,
	Warning     = 2,
	Information = 3,
	Hint        = 4,
}

Diagnostic_Tag :: enum {
	Unnecessary = 1,
	Deprecated  = 2,
}

Diagnostic :: struct {
	range:    Range,
	severity: Diagnostic_Severity,
	source:   string `json:"source,omitempty"`,
	message:  string,
	tags:     []Diagnostic_Tag `json:"tags,omitempty"`,
}

Publish_Diagnostics_Params :: struct {
	uri:         string,
	version:     Maybe(int) `json:"version,omitempty"`,
	diagnostics: []Diagnostic,
}
