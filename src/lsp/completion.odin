package lsp

import "core:encoding/json"
import "core:mem"
import "core:slice"
import "core:strings"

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

Completion_Item_Tag :: enum {
	Deprecated = 1,
}

Completion_Item_Support :: struct {
	snippets:             bool `json:"snippetSupport"`,
	commit_characters:    bool `json:"commitCharactersSupport"`,
	deprecated:           bool `json:"deprecatedSupport"`,
	label_details:        bool `json:"labelDetailsSupport"`,
	documentation_format: []string `json:"documentationFormat"`,
	tags:                 struct {
		value_set: []Completion_Item_Tag `json:"valueSet"`,
	} `json:"tagSupport"`,
}

Completion_Item :: struct {
	label:                 string,
	label_details:         Maybe(Completion_Label_Details) `json:"labelDetails,omitempty"`,
	kind:                  Maybe(Completion_Item_Kind) `json:"kind,omitempty"`,
	detail:                string `json:"detail,omitempty"`,
	is_deprecated:         Maybe(bool) `json:"deprecated,omitempty"`,
	tags:                  []Completion_Item_Tag `json:"tags,omitempty"`,
	documentation:         Maybe(Markup_Content) `json:"documentation,omitempty"`,
	sort_text:             string `json:"sortText,omitempty"`,
	filter_text:           string `json:"filterText,omitempty"`,
	insert_text:           string `json:"insertText,omitempty"`,
	insert_text_format:    Maybe(Insert_Text_Format) `json:"insertTextFormat,omitempty"`,
	text_edit:             Maybe(Text_Edit) `json:"textEdit,omitempty"`,
	additional_text_edits: []Text_Edit `json:"additionalTextEdits,omitempty"`,
	commit_characters:     []string `json:"commitCharacters,omitempty"`,
	data:                  json.Value `json:"data,omitempty"`,
	provider:              Maybe(int) `json:"-"`,
	configuration:         int `json:"-"`,
}

Completion_Label_Details :: struct {
	detail:      string `json:"detail,omitempty"`,
	description: string `json:"description,omitempty"`,
}

Completion_List :: struct {
	is_incomplete: bool `json:"isIncomplete"`,
	items:         []Completion_Item,
}

MAX_COMPLETIONS :: 2_000

cap_completions :: proc(list: ^Completion_List, limit := MAX_COMPLETIONS) {
	if len(list.items) <= limit {
		return
	}
	Ranked :: struct {
		beginning: u64be,
		rest:      string,
		index:     int,
	}
	shared := completion_order(&list.items[0])
	for &item in list.items[1:] {
		shared = shared[:strings.prefix_length(shared, completion_order(&item))]
	}
	ranking := make([]Ranked, len(list.items))
	for &item, i in list.items {
		ranking[i] = {rest = completion_order(&item)[len(shared):], index = i}
		copy(mem.ptr_to_bytes(&ranking[i].beginning), ranking[i].rest)
	}
	slice.sort_by(ranking, proc(a, b: Ranked) -> bool {
		if a.beginning != b.beginning {
			return a.beginning < b.beginning
		}
		return a.rest < b.rest if a.rest != b.rest else a.index < b.index
	})
	best := make([]Completion_Item, limit)
	for &item, i in best {
		item = list.items[ranking[i].index]
	}
	list.items = best
	list.is_incomplete = true
}

completion_order :: proc(item: ^Completion_Item) -> string {
	return item.sort_text if item.sort_text != "" else item.label
}
