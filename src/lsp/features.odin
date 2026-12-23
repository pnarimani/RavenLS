package lsp

import "core:encoding/json"

Reference_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
	ctx:           struct {
		include_declaration: bool `json:"includeDeclaration"`,
	} `json:"context"`,
}

MARKDOWN :: "markdown"
PLAIN_TEXT :: "plaintext"

Markup_Content :: struct {
	kind:  string,
	value: string,
}

Hover :: struct {
	contents: Markup_Content,
	range:    Maybe(Range) `json:"range,omitempty"`,
}

Completion_Trigger_Kind :: enum {
	Invoked                            = 1,
	Trigger_Character                  = 2,
	Trigger_For_Incomplete_Completions = 3,
}

Completion_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
	ctx:           struct {
		trigger_kind:      Completion_Trigger_Kind `json:"triggerKind"`,
		trigger_character: string `json:"triggerCharacter"`,
	} `json:"context"`,
}

Completion_Item_Kind :: enum {
	None           = 0,
	Text           = 1,
	Method         = 2,
	Function       = 3,
	Constructor    = 4,
	Field          = 5,
	Variable       = 6,
	Class          = 7,
	Interface      = 8,
	Module         = 9,
	Property       = 10,
	Unit           = 11,
	Value          = 12,
	Enum           = 13,
	Keyword        = 14,
	Snippet        = 15,
	Color          = 16,
	File           = 17,
	Reference      = 18,
	Folder         = 19,
	Enum_Member    = 20,
	Constant       = 21,
	Struct         = 22,
	Event          = 23,
	Operator       = 24,
	Type_Parameter = 25,
}

Insert_Text_Format :: enum {
	Plain_Text = 1,
	Snippet    = 2,
}

Completion_Item :: struct {
	label:                 string,
	label_details:         Maybe(Completion_Label_Details) `json:"labelDetails,omitempty"`,
	kind:                  Completion_Item_Kind,
	detail:                string `json:"detail,omitempty"`,
	documentation:         Maybe(Markup_Content) `json:"documentation,omitempty"`,
	sort_text:             string `json:"sortText,omitempty"`,
	filter_text:           string `json:"filterText,omitempty"`,
	insert_text:           string `json:"insertText,omitempty"`,
	insert_text_format:    Maybe(Insert_Text_Format) `json:"insertTextFormat,omitempty"`,
	text_edit:             Maybe(Text_Edit) `json:"textEdit,omitempty"`,
	additional_text_edits: []Text_Edit `json:"additionalTextEdits,omitempty"`,
	data:                  json.Value `json:"data,omitempty"`,
}

Completion_Label_Details :: struct {
	detail:      string `json:"detail,omitempty"`,
	description: string `json:"description,omitempty"`,
}

Completion_List :: struct {
	is_incomplete: bool `json:"isIncomplete"`,
	items:         []Completion_Item,
}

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

Rename_Params :: struct {
	text_document: Text_Document_Identifier `json:"textDocument"`,
	position:      Position,
	new_name:      string `json:"newName"`,
}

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

QUICK_FIX :: "quickfix"
REFACTOR :: "refactor"
REFACTOR_EXTRACT :: "refactor.extract"
REFACTOR_INLINE :: "refactor.inline"
REFACTOR_REWRITE :: "refactor.rewrite"
SOURCE_ORGANIZE_IMPORTS :: "source.organizeImports"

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

Symbol_Kind :: enum {
	None           = 0,
	File           = 1,
	Module         = 2,
	Namespace      = 3,
	Package        = 4,
	Class          = 5,
	Method         = 6,
	Property       = 7,
	Field          = 8,
	Constructor    = 9,
	Enum           = 10,
	Interface      = 11,
	Function       = 12,
	Variable       = 13,
	Constant       = 14,
	String         = 15,
	Number         = 16,
	Boolean        = 17,
	Array          = 18,
	Object         = 19,
	Key            = 20,
	Null           = 21,
	Enum_Member    = 22,
	Struct         = 23,
	Event          = 24,
	Operator       = 25,
	Type_Parameter = 26,
}

Document_Symbol :: struct {
	name:            string,
	detail:          string `json:"detail,omitempty"`,
	kind:            Symbol_Kind,
	range:           Range,
	selection_range: Range `json:"selectionRange"`,
	children:        []Document_Symbol `json:"children,omitempty"`,
}

Workspace_Symbol_Params :: struct {
	query: string,
}

Workspace_Symbol :: struct {
	name:           string,
	kind:           Symbol_Kind,
	container_name: string `json:"containerName,omitempty"`,
	location:       Location,
}
