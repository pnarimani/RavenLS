package index

import "core:os"
import "core:slice"
import "core:strings"

@(private)
Global_Symbol :: struct {
	part:   u32,
	symbol: Symbol_Id,
}

@(private)
range_of_key :: proc(rows: []$T, key: u64) -> (first, last: int) #no_bounds_check {
	low, high := 0, len(rows)
	for low < high {
		middle := low + (high - low) / 2
		if rows[middle].key < key {
			low = middle + 1
		} else {
			high = middle
		}
	}
	last = low
	for last < len(rows) && rows[last].key == key {
		last += 1
	}
	return low, last
}

@(private)
find_name :: proc(segment: ^Segment, name: string) -> (id: Name_Id, ok: bool) {
	for id = first_name_from(segment, name); int(id) < len(segment.names); id += 1 {
		candidate := text_of(segment, segment.names[id])
		if candidate == name {
			return id, true
		}
		if len(candidate) != len(name) || !has_folded_prefix(candidate, name) {
			break
		}
	}
	return
}

@(private)
first_name_from :: proc(segment: ^Segment, prefix: string) -> Name_Id {
	low, high := 0, len(segment.names)
	for low < high {
		middle := low + (high - low) / 2
		name := text_of(segment, segment.names[middle])
		is_before := compare_names(name[:min(len(name), len(prefix))], prefix) == .Less && !has_folded_prefix(name, prefix)
		if is_before {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return Name_Id(low)
}

@(private)
names_with_prefix :: proc(segment: ^Segment, prefix: string) -> (first, last: Name_Id) {
	first = first_name_from(segment, prefix)
	low, high := int(first), len(segment.names)
	for low < high {
		middle := low + (high - low) / 2
		if has_folded_prefix(text_of(segment, segment.names[middle]), prefix) {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return first, Name_Id(low)
}

@(private)
has_folded_prefix :: proc(name, prefix: string) -> bool #no_bounds_check {
	if len(name) < len(prefix) {
		return false
	}
	for i in 0 ..< len(prefix) {
		if fold(name[i]) != fold(prefix[i]) {
			return false
		}
	}
	return true
}

@(private)
directory_of :: proc(segment: ^Segment, symbol: Symbol) -> string {
	return text_of(segment, segment.packages[segment.files[symbol.file].pkg].directory)
}

@(private)
is_visible_from :: proc(segment: ^Segment, symbol: Symbol, path: string) -> bool {
	if .File_Private in symbol.flags {
		return text_of(segment, segment.files[symbol.file].path) == path
	}
	if .Package_Private in symbol.flags {
		folder, _ := os.split_path(path)
		return strings.trim_right(folder, `/\`) == directory_of(segment, symbol)
	}
	return true
}

@(private)
is_hidden :: #force_inline proc(part: Part, file: File_Id) -> bool {
	return part.hidden_count > 0 && part.hidden[file / 64] & (1 << (file % 64)) != 0
}

@(private)
key_of_name :: proc(directory, name: string) -> u64 {
	return hash_text(name, hash_text(`".`, hash_text(directory, hash_text(`"`))))
}

@(private)
links_to :: proc(segment: ^Segment, key: u64) -> []Keyed_Symbol {
	return rows_with_key(segment.links, segment.link_filter, key)
}

@(private)
rows_with_key :: proc(rows: []$T, filter: []u64, key: u64) -> []T {
	bit := key & u64(len(filter) * 64 - 1)
	if filter[bit / 64] & (1 << (bit % 64)) == 0 {
		return nil
	}
	first, last := range_of_key(rows, key)
	return rows[first:last]
}

@(private)
filter_of_keys :: proc(rows: []$T, allocator := context.allocator) -> []u64 {
	length := 1
	for length * 64 < len(rows) * 8 {
		length *= 2
	}
	filter := make([]u64, length, allocator)
	for row in rows {
		bit := row.key & u64(length * 64 - 1)
		filter[bit / 64] |= 1 << (bit % 64)
	}
	return filter
}

@(private)
sort_by_key :: proc(rows: []Keyed_Symbol) {
	slice.sort_by(rows, proc(a, b: Keyed_Symbol) -> bool {
		return a.key < b.key || a.key == b.key && a.symbol < b.symbol
	})
}
