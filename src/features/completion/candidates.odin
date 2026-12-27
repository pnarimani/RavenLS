package completion

import "../../index"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../trace"
import "core:slice"
import "core:strings"

@(private)
MAX_ITEMS :: 1_000

@(private)
DEPRECATED_PENALTY :: 40

@(private = "file")
SORT_KEY_LENGTH :: 3

Candidate :: struct {
	label:       string,
	filter:      string,
	insert:      string,
	kind:        lsp.Completion_Item_Kind,
	symbol:      ^sema.Symbol,
	declaration: ^index.Declaration,
	needed:      request.New_Import,
	start:       int,
	end:         int,
	edits:       []lsp.Text_Edit,
	detail:      string,
	snippet:     bool,
	score:       i32,
	order:       i32,
}

Completer :: struct {
	using place:   Place,
	ctx:           ^request.Context,
	session:       ^sema.Session,
	purpose:       Slot,
	expected:      ^sema.Type,
	is_key:        bool,
	restriction:   Restriction,
	pattern:       index.Pattern,
	candidates:    [dynamic]Candidate,
	visible:       []sema.Visible_Name,
	imports:       request.Import_Names,
	importers:     index.Importers,
	import_edits:  map[request.New_Import][]lsp.Text_Edit,
	package_names: map[string]string,
	is_incomplete: bool,
}

@(private)
score_of :: proc(c: ^Completer, name: string) -> (score: i32, is_match: bool) {
	score = index.match_score(name, &c.pattern)
	return score, score != index.NO_MATCH
}

offer :: proc(c: ^Completer, candidate: Candidate, bonus: i32 = 0) {
	score, is_match := score_of(c, candidate.filter if candidate.filter != "" else candidate.label)
	if !is_match || !admits(c, candidate) {
		return
	}
	added := candidate
	if added.start == 0 {
		added.start = c.start
	}
	added.score = score + bonus
	if candidate.symbol != nil && is_deprecated(candidate.symbol) {
		added.score -= DEPRECATED_PENALTY
	}
	append(&c.candidates, added)
}

finish :: proc(c: ^Completer) -> (list: lsp.Completion_List) {
	trace.zone("completion: finish")
	trace.note("completion: candidates", len(c.candidates))
	trace.begin("completion: sort")
	slice.sort_by(c.candidates[:], proc(a, b: Candidate) -> bool {
		if a.score != b.score {
			return a.score > b.score
		}
		return a.order < b.order if a.order != b.order else a.label < b.label
	})
	trace.end()
	list.is_incomplete = c.is_incomplete || len(c.candidates) > MAX_ITEMS
	list.items = make([]lsp.Completion_Item, min(len(c.candidates), MAX_ITEMS))
	range := request.range_of(c.ctx, c.ctx.file, c.start, c.end)
	keys := make([]byte, len(list.items) * SORT_KEY_LENGTH)
	for &item, i in list.items {
		candidate := &c.candidates[i]
		end := candidate.end if candidate.end != 0 else c.end
		item = item_of(c, candidate, range if candidate.start == c.start && end == c.end else request.range_of(c.ctx, c.ctx.file, candidate.start, end))
		item.sort_text = sort_key(keys[i * SORT_KEY_LENGTH:][:SORT_KEY_LENGTH], i)
	}
	return
}

@(private = "file")
sort_key :: proc(key: []byte, position: int) -> string {
	HEX := "0123456789abcdef"
	key[0], key[1], key[2] = HEX[position >> 8 & 15], HEX[position >> 4 & 15], HEX[position & 15]
	return string(key)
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
	if candidate.start != c.start {
		item.filter_text = strings.concatenate({c.text[candidate.start:c.start], candidate.filter if candidate.filter != "" else candidate.label})
	}
	item.additional_text_edits = candidate.edits
	if candidate.needed.path != "" {
		edits := import_edit(c, candidate.needed)
		item.additional_text_edits = edits if len(candidate.edits) == 0 else slice.concatenate([][]lsp.Text_Edit{edits, candidate.edits})
	}
	write_insertion(c, &item, candidate, range)
	return
}
