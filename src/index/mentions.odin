package index

import "core:strings"

Indexed_File :: struct {
	path:      string,
	is_active:  bool,
	is_generic: bool,
	place:      File_Place,
}

@(private = "file")
PROBES :: 3

files_mentioning :: proc(snapshot: ^Snapshot, name: string, allocator := context.allocator) -> []Indexed_File {
	found := make([dynamic]Indexed_File, allocator)
	hash := mix(hash_text(name))
	for part in snapshot.parts {
		segment := part.segment
		if !segment.has_workspace_files {
			continue
		}
		for file, i in segment.files {
			if is_hidden(part, File_Id(i)) || !segment.packages[file.pkg].is_in_workspace {
				continue
			}
			if may_contain(segment.filters[file.first_filter:][:file.filter_length], hash) {
				append(&found, Indexed_File{text_of(segment, file.path), file.is_active, file.is_generic, {segment, File_Id(i)}})
			}
		}
	}
	return found[:]
}

files_of_packages :: proc(snapshot: ^Snapshot, packages: Importers, is_every_package: bool, own_directory: string, allocator := context.allocator) -> []string {
	found := make([dynamic]string, allocator)
	own := hash_text(own_directory)
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			key := segment.package_keys[file.pkg]
			is_searched := segment.packages[file.pkg].is_in_workspace && (is_every_package || key in packages)
			if (is_searched || key == own) && !is_hidden(part, File_Id(i)) {
				append(&found, text_of(segment, file.path))
			}
		}
	}
	return found[:]
}

inactive_files :: proc(snapshot: ^Snapshot, allocator := context.allocator) -> []string {
	found := make([dynamic]string, allocator)
	for part in snapshot.parts {
		segment := part.segment
		if !segment.has_workspace_files {
			continue
		}
		for file, i in segment.files {
			if !file.is_active && segment.packages[file.pkg].is_in_workspace && !is_hidden(part, File_Id(i)) {
				append(&found, text_of(segment, file.path))
			}
		}
	}
	return found[:]
}

has_word :: proc(code, word: string) -> bool {
	return next_word(code, word, 0) >= 0
}

next_word :: proc(code, word: string, from: int) -> (offset: int) {
	if word == "" {
		return -1
	}
	for start := from; start + len(word) <= len(code); {
		found := strings.index(code[start:], word)
		if found < 0 {
			return -1
		}
		first, end := start + found, start + found + len(word)
		if (first == 0 || !is_word_byte(code[first - 1])) && (end == len(code) || !is_word_byte(code[end])) {
			return first
		}
		start = first + 1
	}
	return -1
}

@(private)
filter_of_words :: proc(code: string, allocator := context.allocator) -> []u64 #no_bounds_check {
	length := 1
	for length * 64 < len(code) {
		length *= 2
	}
	filter := make([]u64, length, allocator)
	last_bit := u64(length * 64 - 1)
	for offset := 0; offset < len(code); offset += 1 {
		if !is_word_byte(code[offset]) {
			continue
		}
		hash := FNV_START
		for offset < len(code) && is_word_byte(code[offset]) {
			hash = (hash ~ u64(code[offset])) * 0x100000001b3
			offset += 1
		}
		probe := mix(hash)
		for _ in 0 ..< PROBES {
			filter[(probe & last_bit) >> 6] |= 1 << (probe & 63)
			probe >>= 21
		}
	}
	return filter
}

@(private = "file")
may_contain :: proc(filter: []u64, hash: u64) -> bool #no_bounds_check {
	if len(filter) == 0 {
		return true
	}
	last_bit := u64(len(filter) * 64 - 1)
	probe := hash
	for _ in 0 ..< PROBES {
		if filter[(probe & last_bit) >> 6] & (1 << (probe & 63)) == 0 {
			return false
		}
		probe >>= 21
	}
	return true
}

@(private = "file")
mix :: #force_inline proc "contextless" (hash: u64) -> u64 {
	mixed := (hash ~ (hash >> 33)) * 0xff51afd7ed558ccd
	return mixed ~ (mixed >> 33)
}

is_word_byte :: #force_inline proc "contextless" (character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return true
	}
	return false
}
