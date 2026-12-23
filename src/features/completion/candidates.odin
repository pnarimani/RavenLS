package completion

import "../../index"
import "../../lsp"
import "../../request"
import "../../sema"
import "core:fmt"
import "core:slice"

@(private)
MAX_ITEMS :: 1_000

@(private)
DEPRECATED_PENALTY :: 40

@(private)
Candidate :: struct {
	label:       string,
	filter:      string,
	insert:      string,
	kind:        lsp.Completion_Item_Kind,
	symbol:      ^sema.Symbol,
	declaration: ^index.Declaration,
	needed:      request.New_Import,
	detail:      string,
	snippet:     bool,
	score:       i32,
	order:       i32,
}

@(private)
Completer :: struct {
	using place:   Place,
	ctx:           ^request.Context,
	session:       ^sema.Session,
	purpose:       Slot,
	expected:      ^sema.Type,
	is_key:        bool,
	candidates:    [dynamic]Candidate,
	visible:       []sema.Visible_Name,
	imports:       request.Import_Names,
	importers:     request.Importers,
	is_importer:   map[string]bool,
	import_edits:  map[request.New_Import][]lsp.Text_Edit,
	is_incomplete: bool,
}

@(private)
score_of :: proc(c: ^Completer, name: string) -> (score: i32, is_match: bool) {
	score = index.fuzzy_score(name, c.prefix)
	return score, score != index.NO_MATCH
}

@(private)
offer :: proc(c: ^Completer, candidate: Candidate, bonus: i32 = 0) {
	score, is_match := score_of(c, candidate.filter if candidate.filter != "" else candidate.label)
	if !is_match {
		return
	}
	added := candidate
	added.score = score + bonus
	if candidate.symbol != nil && is_deprecated(candidate.symbol) {
		added.score -= DEPRECATED_PENALTY
	}
	append(&c.candidates, added)
}

@(private)
finish :: proc(c: ^Completer) -> (list: lsp.Completion_List) {
	slice.sort_by(c.candidates[:], proc(a, b: Candidate) -> bool {
		if a.score != b.score {
			return a.score > b.score
		}
		return a.order < b.order if a.order != b.order else a.label < b.label
	})
	list.is_incomplete = c.is_incomplete || len(c.candidates) > MAX_ITEMS
	list.items = make([]lsp.Completion_Item, min(len(c.candidates), MAX_ITEMS))
	range := request.range_of(c.ctx, c.ctx.file, c.start, c.end)
	for &item, i in list.items {
		item = item_of(c, &c.candidates[i], range)
		item.sort_text = fmt.aprintf("%03x", i)
	}
	return
}

@(private = "file")
item_of :: proc(c: ^Completer, candidate: ^Candidate, range: lsp.Range) -> (item: lsp.Completion_Item) {
	item = {
		label       = candidate.label,
		kind        = candidate.kind,
		detail      = candidate.detail,
		filter_text = candidate.filter,
	}
	if candidate.symbol != nil {
		describe(c, &item, candidate.symbol)
	}
	if candidate.declaration != nil {
		describe_declaration(c, &item, candidate)
	}
	if candidate.needed.path != "" {
		item.additional_text_edits = import_edit(c, candidate.needed)
	}
	write_insertion(c, &item, candidate, range)
	return
}
