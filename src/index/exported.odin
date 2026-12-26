package index

Name_Query :: struct {
	name:               string,
	is_prefix:          bool,
	from:               string,
	limit:              int,
	leaves_out_builtin: bool,
	with_untaken:       bool,
}

@(private = "file")
IN_WORKSPACE :: 1 << 20
@(private = "file")
SAME_CASE :: 1 << 21

exported :: proc(snapshot: ^Snapshot, query: Name_Query, allocator := context.allocator) -> []Declaration {
	ranking := begin_ranking(snapshot, query.limit)
	for part, part_number in snapshot.parts {
		segment := part.segment
		first, last := names_to_search(segment, query)
		for name in first ..< last {
			written := text_of(segment, segment.names[name])
			score := -i32(len(written))
			if written == query.name {
				score += SAME_CASE
			}
			if score + IN_WORKSPACE < lowest_useful_score(&ranking) {
				continue
			}
			for id in segment.first_symbols[name] ..< segment.first_symbols[name + 1] {
				symbol := segment.symbols[id]
				if query.leaves_out_builtin && .Builtin in symbol.flags || .Untaken in symbol.flags && !query.with_untaken {
					continue
				}
				if is_hidden(part, symbol.file) || !is_visible_from(segment, symbol, query.from) {
					continue
				}
				bonus := i32(IN_WORKSPACE) if segment.packages[segment.files[symbol.file].pkg].is_in_workspace else 0
				rank(&ranking, {{u32(part_number), id}, score + bonus})
			}
		}
	}
	return finish_ranking(&ranking, allocator)
}

@(private = "file")
names_to_search :: proc(segment: ^Segment, query: Name_Query) -> (first, last: Name_Id) {
	if !query.is_prefix {
		id, is_known := find_name(segment, query.name)
		return id, id + 1 if is_known else id
	}
	first = first_name_from(segment, query.name)
	last = first
	for int(last) < len(segment.names) && has_folded_prefix(text_of(segment, segment.names[last]), query.name) {
		last += 1
	}
	return
}
