package index

import "../cancellation"

Importable_Query :: struct {
	text:      string,
	limit:     int,
	kinds:     bit_set[Kind;u16],
	importers: Importers,
	imported:  []string,
}

@(private = "file")
UNUSABLE :: Flags{.Package_Private, .File_Private, .Builtin, .Test}

@(private = "file")
NAMES_BETWEEN_CHECKS :: 1 << 11

@(private = "file")
Search :: struct {
	using query: Importable_Query,
	pattern:     Pattern,
	ranking:     Ranking,
	token:       ^cancellation.Token,
}

search_importable :: proc(snapshot: ^Snapshot, query: Importable_Query, token: ^cancellation.Token = nil, allocator := context.allocator) -> []Declaration {
	if query.text == "" {
		return nil
	}
	search := Search{query, prepare_pattern(query.text), begin_ranking(snapshot, query.limit), token}
	if search.kinds == {} {
		search.kinds = ~{.Foreign_Library}
	}
	bonuses := make([][]i32, len(snapshot.parts), context.temp_allocator)
	for part, i in snapshot.parts {
		bonuses[i] = bonuses_of_packages(&search, part.segment)
		segment := part.segment
		for id := first_name_from(segment, query.text); int(id) < len(segment.names); id += 1 {
			name := text_of(segment, segment.names[id])
			if !has_folded_prefix(name, query.text) || is_time_to_stop(&search, int(id)) {
				break
			}
			rank_symbols(&search, i, id, score_of_prefix(name, query.text), bonuses[i])
		}
	}
	for i in 0 ..< len(snapshot.parts) {
		rank_words(&search, i, bonuses[i])
	}
	if token != nil && cancellation.is_cancelled(token) {
		return nil
	}
	return finish_ranking(&search.ranking, allocator)
}

@(private = "file")
is_time_to_stop :: #force_inline proc(search: ^Search, step: int) -> bool {
	return step % NAMES_BETWEEN_CHECKS == 0 && search.token != nil && cancellation.is_cancelled(search.token)
}

@(private = "file")
score_of_prefix :: proc(name, prefix: string) -> i32 {
	same_case := 0
	for i in 0 ..< len(prefix) {
		same_case += int(name[i] == prefix[i])
	}
	return i32(Match.Prefix) * CLASS + i32(same_case * 4 - min(len(name) - len(prefix), 40))
}

@(private = "file")
rank_words :: proc(search: ^Search, part_number: int, bonuses: []i32) #no_bounds_check {
	segment := search.ranking.snapshot.parts[part_number].segment
	letters := letters_in(search.text)
	first := fold(search.text[0])
	if lowest_useful_score(&search.ranking) >= i32(Match.Prefix) * CLASS {
		return
	}
	for name_letters, id in segment.letters {
		if id % NAMES_BETWEEN_CHECKS == 0 && is_time_to_stop(search, id) {
			return
		}
		if name_letters & letters != letters || !can_match_words(&segment.name_shapes[id], search.text, first) {
			continue
		}
		name := text_of(segment, segment.names[id])
		if match_words(name, &search.pattern) && !has_folded_prefix(name, search.text) {
			rank_symbols(search, part_number, Name_Id(id), i32(Match.Words) * CLASS + fuzzy_score(name, search.text), bonuses)
		}
	}
}

@(private = "file")
rank_symbols :: proc(search: ^Search, part_number: int, name: Name_Id, score: i32, bonuses: []i32) {
	part := search.ranking.snapshot.parts[part_number]
	segment := part.segment
	needed := lowest_useful_score(&search.ranking)
	for id in segment.first_symbols[name] ..< segment.first_symbols[name + 1] {
		symbol := segment.symbols[id]
		bonus := bonuses[segment.files[symbol.file].pkg]
		if bonus == NO_MATCH || score + bonus < needed || symbol.kind not_in search.kinds || symbol.flags & UNUSABLE != {} || is_hidden(part, symbol.file) {
			continue
		}
		rank(&search.ranking, {{u32(part_number), id}, score + bonus})
	}
}

@(private = "file")
bonuses_of_packages :: proc(search: ^Search, segment: ^Segment) -> []i32 {
	bonuses := make([]i32, len(segment.packages), context.temp_allocator)
	for &bonus, i in bonuses {
		pkg := package_of(segment, Package_Id(i))
		switch {
		case pkg.is_outside || pkg.name == "main" || segment.package_keys[i] in search.importers:
			bonus = NO_MATCH
		case is_among(search.imported, pkg.directory):
			bonus = CLASS / 2
		case is_rarely_imported(pkg):
			bonus = -CLASS
		}
	}
	return bonuses
}

@(private = "file")
is_among :: proc(directories: []string, directory: string) -> bool {
	for candidate in directories {
		if candidate == directory {
			return true
		}
	}
	return false
}

is_rarely_imported :: proc(pkg: Package) -> bool {
	path := pkg.import_path if pkg.import_path != "" else pkg.directory
	switch folder := last_folder(path); folder {
	case "tests", "test", "generated", "example", "examples":
		return true
	case:
		return folder != "" && folder[0] == '_'
	}
}
