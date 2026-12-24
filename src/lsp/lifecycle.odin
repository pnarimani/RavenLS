package lsp

import "core:encoding/json"

Initialize_Params :: struct {
	root_uri:          Maybe(string) `json:"rootUri"`,
	workspace_folders: []Workspace_Folder `json:"workspaceFolders"`,
	capabilities:      Client_Capabilities,
	client_info:       Client_Info `json:"clientInfo"`,
}

Client_Info :: struct {
	name: string,
}

Workspace_Folder :: struct {
	uri:  string,
	name: string,
}

Did_Change_Workspace_Folders_Params :: struct {
	event: struct {
		added:   []Workspace_Folder,
		removed: []Workspace_Folder,
	},
}

Initialize_Result :: struct {
	capabilities: Server_Capabilities,
	server_info:  Server_Info `json:"serverInfo"`,
}

Server_Info :: struct {
	name:    string,
	version: string,
}

Client_Capabilities :: struct {
	general:       struct {
		position_encodings: []string `json:"positionEncodings"`,
	},
	workspace:     struct {
		apply_edit:                bool `json:"applyEdit"`,
		execute_command:           Maybe(Dynamic_Registration) `json:"executeCommand"`,
		did_change_watched_files:  Dynamic_Registration `json:"didChangeWatchedFiles"`,
		workspace_edit:            struct {
			document_changes: bool `json:"documentChanges"`,
		} `json:"workspaceEdit"`,
		semantic_tokens:           Refresh_Support `json:"semanticTokens"`,
		inlay_hint:                Refresh_Support `json:"inlayHint"`,
	},
	text_document: struct {
		code_action:         struct {
			data_support:     bool `json:"dataSupport"`,
			disabled_support: bool `json:"disabledSupport"`,
			resolve_support:  struct {
				properties: []string,
			} `json:"resolveSupport"`,
			literal_support: Maybe(Code_Action_Literal_Support) `json:"codeActionLiteralSupport"`,
		} `json:"codeAction"`,
		publish_diagnostics: struct {
			related_information: bool `json:"relatedInformation"`,
			tag_support:         struct {
				value_set: []Diagnostic_Tag `json:"valueSet"`,
			} `json:"tagSupport"`,
		} `json:"publishDiagnostics"`,
		completion:          struct {
			completion_item: Completion_Item_Support `json:"completionItem"`,
		},
		hover:               struct {
			content_format: []string `json:"contentFormat"`,
		},
		signature_help:      struct {
			signature_information: struct {
				documentation_format:     []string `json:"documentationFormat"`,
				active_parameter_support: bool `json:"activeParameterSupport"`,
			} `json:"signatureInformation"`,
		} `json:"signatureHelp"`,
		document_symbol:     struct {
			hierarchical: bool `json:"hierarchicalDocumentSymbolSupport"`,
		} `json:"documentSymbol"`,
		folding_range:       struct {
			line_folding_only: bool `json:"lineFoldingOnly"`,
		} `json:"foldingRange"`,
		semantic_tokens:     Semantic_Tokens_Client `json:"semanticTokens"`,
	} `json:"textDocument"`,
}

Refresh_Support :: struct {
	refresh_support: bool `json:"refreshSupport"`,
}

Flag_Or_Options :: json.Value

offers :: proc(value: Flag_Or_Options) -> bool {
	#partial switch given in value {
	case json.Boolean:
		return bool(given)
	case json.Object:
		return true
	}
	return false
}

option_of :: proc(value: Flag_Or_Options, name: string) -> bool {
	given, _ := value.(json.Object)
	set, _ := given[name].(json.Boolean)
	return bool(set)
}

Dynamic_Registration :: struct {
	dynamic_registration: bool `json:"dynamicRegistration"`,
}

Code_Action_Literal_Support :: struct {
	code_action_kind: struct {
		value_set: []string `json:"valueSet"`,
	} `json:"codeActionKind"`,
}

Text_Document_Sync_Kind :: enum {
	None        = 0,
	Full        = 1,
	Incremental = 2,
}

Text_Document_Sync_Options :: struct {
	open_close: bool `json:"openClose"`,
	change:     Text_Document_Sync_Kind,
	save:       bool,
}

Workspace_Folders_Options :: struct {
	supported:            bool,
	change_notifications: bool `json:"changeNotifications"`,
}

Server_Capabilities :: struct {
	workspace:                   struct {
		workspace_folders: Workspace_Folders_Options `json:"workspaceFolders"`,
	},
	position_encoding:           string `json:"positionEncoding"`,
	text_document_sync:          Text_Document_Sync_Options `json:"textDocumentSync"`,
	completion_provider:         Maybe(Completion_Options) `json:"completionProvider,omitempty"`,
	signature_help_provider:     Maybe(Signature_Help_Options) `json:"signatureHelpProvider,omitempty"`,
	code_action_provider:        Maybe(Code_Action_Options) `json:"codeActionProvider,omitempty"`,
	rename_provider:             Maybe(Rename_Options) `json:"renameProvider,omitempty"`,
	document_link_provider:      Maybe(Resolve_Options) `json:"documentLinkProvider,omitempty"`,
	semantic_tokens_provider:    Maybe(Semantic_Tokens_Options) `json:"semanticTokensProvider,omitempty"`,
	on_type_formatting_provider: Maybe(On_Type_Formatting_Options) `json:"documentOnTypeFormattingProvider,omitempty"`,
	execute_command_provider:    Maybe(Execute_Command_Options) `json:"executeCommandProvider,omitempty"`,
	hover_provider:              bool `json:"hoverProvider"`,
	definition_provider:         bool `json:"definitionProvider"`,
	declaration_provider:        bool `json:"declarationProvider"`,
	type_definition_provider:    bool `json:"typeDefinitionProvider"`,
	implementation_provider:     bool `json:"implementationProvider"`,
	references_provider:         bool `json:"referencesProvider"`,
	document_highlight_provider: bool `json:"documentHighlightProvider"`,
	document_symbol_provider:    bool `json:"documentSymbolProvider"`,
	workspace_symbol_provider:   bool `json:"workspaceSymbolProvider"`,
	formatting_provider:         bool `json:"documentFormattingProvider"`,
	range_formatting_provider:   bool `json:"documentRangeFormattingProvider"`,
	folding_range_provider:      bool `json:"foldingRangeProvider"`,
	selection_range_provider:    bool `json:"selectionRangeProvider"`,
	inlay_hint_provider:         bool `json:"inlayHintProvider"`,
	call_hierarchy_provider:     bool `json:"callHierarchyProvider"`,
}

Resolve_Options :: struct {
	resolve_provider: bool `json:"resolveProvider"`,
}

Completion_Options :: struct {
	trigger_characters: []string `json:"triggerCharacters,omitempty"`,
	resolve_provider:   bool `json:"resolveProvider"`,
}

Signature_Help_Options :: struct {
	trigger_characters:   []string `json:"triggerCharacters,omitempty"`,
	retrigger_characters: []string `json:"retriggerCharacters,omitempty"`,
}

Code_Action_Options :: struct {
	code_action_kinds: []string `json:"codeActionKinds,omitempty"`,
	resolve_provider:  bool `json:"resolveProvider"`,
}

Rename_Options :: struct {
	prepare_provider: bool `json:"prepareProvider"`,
}

Semantic_Tokens_Options :: struct {
	legend: struct {
		token_types:     []string `json:"tokenTypes"`,
		token_modifiers: []string `json:"tokenModifiers"`,
	},
	full:   Maybe(Semantic_Tokens_Full) `json:"full,omitempty"`,
	range:  bool,
}

Semantic_Tokens_Full :: struct {
	delta: bool,
}

On_Type_Formatting_Options :: struct {
	first_trigger_character: string `json:"firstTriggerCharacter"`,
	more_trigger_character:  []string `json:"moreTriggerCharacter,omitempty"`,
}

Execute_Command_Options :: struct {
	commands: []string,
}

Registration_Params :: struct {
	registrations: []Registration,
}

Registration :: struct {
	id:               string,
	method:           string,
	register_options: Watched_Files_Options `json:"registerOptions"`,
}

Watched_Files_Options :: struct {
	watchers: []File_System_Watcher,
}

WATCH_CREATED :: 1
WATCH_DELETED :: 4

File_System_Watcher :: struct {
	glob_pattern: string `json:"globPattern"`,
	kind:         Maybe(int) `json:"kind,omitempty"`,
}

Cancel_Params :: struct {
	id: Request_Id,
}

Message_Type :: enum {
	Error   = 1,
	Warning = 2,
	Info    = 3,
	Log     = 4,
}

Show_Message_Params :: struct {
	type:    Message_Type,
	message: string,
}
