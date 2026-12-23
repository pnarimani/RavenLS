package index

import "../cancellation"
import "core:strings"

Search_Query :: struct {
	text:                 string,
	limit:                int,
	from:                 string,
	is_only_in_workspace: bool,
	leaves_out_private:   bool,
	leaves_out:           Flags,
	kinds:                bit_set[Kind;u16],
}

@(private = "file")
WORKSPACE_BONUS :: 40

@(private = "file")
NAMES_BETWEEN_CHECKS :: 1 << 11

search :: proc(snapshot: ^Snapshot, query: Search_Query, token: ^cancellation.Token = nil, allocator := context.allocator) -> []Declaration {
	query := query
	dot := strings.last_index_byte(query.text, '.')
	package_pattern := query.text[:max(dot, 0)]
	pattern := strings.trim_space(query.text[dot + 1:])
	query.is_only_in_workspace ||= query.text == ""
	if query.kinds == {} {
		query.kinds = ~{}
	}
	letters := letters_in(pattern)
	places := letters_of_pattern(pattern)

	ranking := begin_ranking(snapshot, query.limit)
	for part, part_number in snapshot.parts {
		segment := part.segment
		if query.is_only_in_workspace && !segment.has_workspace_files {
			continue
		}
		highest_bonus := i32(WORKSPACE_BONUS) if segment.has_workspace_files else 0
		accepted := packages_to_search(segment, query, package_pattern)
		for name_letters, rank_of_name in segment.letters {
			if rank_of_name % NAMES_BETWEEN_CHECKS == 0 && token != nil && cancellation.is_cancelled(token) {
				return nil
			}
			if name_letters & letters != letters {
				continue
			}
			needed := lowest_useful_score(&ranking) - highest_bonus
			if highest_score(&segment.name_shapes[rank_of_name], pattern) < needed {
				continue
			}
			name := text_of(segment, segment.names[rank_of_name])
			if highest_score_of_letters(name, pattern, &places) < max(needed, NO_MATCH + 1) {
				continue
			}
			score := fuzzy_score(name, pattern)
			if score == NO_MATCH || score < needed {
				continue
			}
			for id in segment.first_symbols[rank_of_name] ..< segment.first_symbols[rank_of_name + 1] {
				symbol := segment.symbols[id]
				if symbol.kind not_in query.kinds || symbol.flags & query.leaves_out != {} {
					continue
				}
				pkg := segment.files[symbol.file].pkg
				if !accepted[pkg] || is_hidden(part, symbol.file) || query.leaves_out_private && !is_visible_from(segment, symbol, query.from) {
					continue
				}
				bonus := i32(WORKSPACE_BONUS) if segment.packages[pkg].is_in_workspace else 0
				rank(&ranking, {{u32(part_number), id}, score + bonus})
			}
		}
	}
	return finish_ranking(&ranking, allocator)
}

@(private = "file")
packages_to_search :: proc(segment: ^Segment, query: Search_Query, pattern: string) -> []bool {
	accepted := make([]bool, len(segment.packages), context.temp_allocator)
	for row, i in segment.packages {
		is_in_scope := row.is_in_workspace || !query.is_only_in_workspace
		accepted[i] = is_in_scope && (pattern == "" || matches_prefix(package_of(segment, Package_Id(i)), pattern))
	}
	return accepted
}
