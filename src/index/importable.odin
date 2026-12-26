package index

import "../cancellation"
import "../trace"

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
	trace.zone("index: search importable", query.text)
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
		rank_prefix(&search, i, bonuses[i])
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
rank_prefix :: proc(search: ^Search, part_number: int, bonuses: []i32) #no_bounds_check {
	trace.zone("index: rank prefix")
	segment := search.ranking.snapshot.parts[part_number].segment
	first, last := names_with_prefix(segment, search.text)
	for id in first ..< last {
		if is_time_to_stop(search, int(id)) {
			return
		}
		highest := highest_score_of_prefix(int(segment.name_shapes[id].length), len(search.text))
		if can_rank(search, segment, id, highest, bonuses) {
			rank_symbols(search, part_number, id, score_of_prefix(text_of(segment, segment.names[id]), search.text), bonuses)
		}
	}
}

@(private = "file")
can_rank :: #force_inline proc(search: ^Search, segment: ^Segment, name: Name_Id, highest: i32, bonuses: []i32) -> bool #no_bounds_check {
	needed := lowest_useful_score(&search.ranking)
	for id in segment.first_symbols[name] ..< segment.first_symbols[name + 1] {
		bonus := bonuses[segment.files[segment.symbols[id].file].pkg]
		if bonus != NO_MATCH && highest + bonus >= needed {
			return true
		}
	}
	return false
}

@(private = "file")
highest_score_of_prefix :: #force_inline proc(name_length, prefix_length: int) -> i32 {
	return i32(Match.Prefix) * CLASS + i32(prefix_length * 4 - clamp(name_length - prefix_length, 0, 40))
}

@(private = "file")
score_of_prefix :: proc(name, prefix: string) -> i32 {
	other_case := 0
	for i in 0 ..< len(prefix) {
		other_case += int(name[i] != prefix[i])
	}
	return highest_score_of_prefix(len(name), len(prefix)) - i32(other_case * 4)
}

@(private = "file")
rank_words :: proc(search: ^Search, part_number: int, bonuses: []i32) #no_bounds_check {
	trace.zone("index: rank words")
	segment := search.ranking.snapshot.parts[part_number].segment
	letters := letters_in(search.text)
	first := fold(search.text[0])
	if lowest_useful_score(&search.ranking) > i32(Match.Prefix) * CLASS - CLASS / 4 {
		return
	}
	for name_letters, id in segment.letters {
		if id % NAMES_BETWEEN_CHECKS == 0 && is_time_to_stop(search, id) {
			return
		}
		if name_letters & letters != letters || !can_match_words(&segment.name_shapes[id], search.text, first) {
			continue
		}
		highest := i32(Match.Words) * CLASS + highest_score(&segment.name_shapes[id], search.text)
		if !can_rank(search, segment, Name_Id(id), highest, bonuses) {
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
