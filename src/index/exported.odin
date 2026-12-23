package index

import "core:slice"

Name_Query :: struct {
	name:      string,
	is_prefix: bool,
	from:      string,
	limit:     int,
}

exported :: proc(snapshot: ^Snapshot, query: Name_Query, allocator := context.allocator) -> []Declaration {
	found := make([dynamic]Global_Symbol, context.temp_allocator)
	for part, part_number in snapshot.parts {
		segment := part.segment
		first, last := names_to_search(segment, query)
		for id in segment.first_symbols[first] ..< segment.first_symbols[last] {
			symbol := segment.symbols[id]
			if !is_hidden(part, symbol.file) && is_visible_from(segment, symbol, query.from) {
				append(&found, Global_Symbol{u32(part_number), id})
			}
		}
	}
	context.user_ptr = snapshot
	slice.sort_by(found[:], proc(a, b: Global_Symbol) -> bool {
		return comes_first((^Snapshot)(context.user_ptr), a, b)
	})
	count := min(query.limit, len(found)) if query.limit > 0 else len(found)
	declarations := make([]Declaration, count, allocator)
	for &declaration, i in declarations {
		declaration = declaration_of(snapshot.parts[found[i].part].segment, found[i].symbol)
	}
	return declarations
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

@(private = "file")
comes_first :: proc(snapshot: ^Snapshot, a, b: Global_Symbol) -> bool {
	first, second := snapshot.parts[a.part].segment, snapshot.parts[b.part].segment
	x, y := first.symbols[a.symbol], second.symbols[b.symbol]
	pkg_x, pkg_y := first.packages[first.files[x.file].pkg], second.packages[second.files[y.file].pkg]
	if pkg_x.is_in_workspace != pkg_y.is_in_workspace {
		return pkg_x.is_in_workspace
	}
	directory_x, directory_y := text_of(first, pkg_x.directory), text_of(second, pkg_y.directory)
	if directory_x != directory_y {
		return directory_x < directory_y
	}
	return compare_names(text_of(first, first.names[x.name]), text_of(second, second.names[y.name])) == .Less
}
