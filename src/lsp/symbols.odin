package lsp

Symbol_Kind :: enum {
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

Symbol_Tag :: enum {
	Deprecated = 1,
}

Document_Symbol :: struct {
	name:            string,
	detail:          string `json:"detail,omitempty"`,
	kind:            Symbol_Kind,
	tags:            []Symbol_Tag `json:"tags,omitempty"`,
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
	tags:           []Symbol_Tag `json:"tags,omitempty"`,
	container_name: string `json:"containerName,omitempty"`,
	location:       Location,
}

Document_Symbols :: union {
	[]Document_Symbol,
	[]Workspace_Symbol,
}
