package index

import "core:strings"

@(private)
MAX_TYPE_LENGTH :: 4096

@(private)
Names_Of_Types :: struct {
	snapshot: ^Snapshot,
	known:    map[string]string,
}

@(private)
begin_names :: proc(snapshot: ^Snapshot) -> Names_Of_Types {
	return {snapshot, make(map[string]string, context.temp_allocator)}
}

@(private)
without_aliases :: proc(names: ^Names_Of_Types, type: string) -> string {
	if !strings.contains_rune(type, '"') {
		return type
	}
	if plain, is_known := names.known[type]; is_known {
		return plain
	}
	names.known[type] = type
	written := strings.builder_make(context.temp_allocator)
	for rest := type; rest != ""; {
		length := length_of_name(rest)
		if length == 0 {
			strings.write_byte(&written, rest[0])
			rest = rest[1:]
			continue
		}
		name := rest[:length]
		if name != type {
			strings.write_string(&written, without_aliases(names, name))
		} else {
			target := target_of_alias(names.snapshot, name)
			strings.write_string(&written, without_aliases(names, target) if target != "" else name)
		}
		rest = rest[length:]
	}
	plain := strings.to_string(written) if strings.builder_len(written) <= MAX_TYPE_LENGTH else type
	names.known[type] = plain
	return plain
}

@(private)
spellings_of :: proc(snapshot: ^Snapshot, type: string) -> []string {
	context.allocator = context.temp_allocator
	found := make([dynamic]string)
	append(&found, type)
	seen := make(map[string]bool)
	seen[type] = true
	for next := 0; next < len(found); next += 1 {
		start := 0
		for {
			suffix := found[next][start:]
			key := hash_text(suffix)
			for part in snapshot.parts {
				for link in links_to(part.segment, key) {
					symbol := part.segment.symbols[link.symbol]
					if .Renames not_in symbol.flags || is_hidden(part, symbol.file) || text_of(part.segment, symbol.type) != suffix {
						continue
					}
					spelling := strings.concatenate({found[next][:start], name_of_type(part.segment, symbol)})
					if spelling not_in seen {
						seen[spelling] = true
						append(&found, spelling)
					}
				}
			}
			_, length := constructor_of(suffix)
			if length == 0 {
				break
			}
			start += length
		}
	}
	return found[:]
}

@(private = "file")
target_of_alias :: proc(snapshot: ^Snapshot, type: string) -> string {
	directory, name := parts_of_named_type(type)
	for part in snapshot.parts {
		segment := part.segment
		name_id := find_name(segment, name) or_continue
		for id in segment.first_symbols[name_id] ..< segment.first_symbols[name_id + 1] {
			symbol := segment.symbols[id]
			if .Renames in symbol.flags && .Untaken not_in symbol.flags && !is_hidden(part, symbol.file) && directory_of(segment, symbol) == directory {
				return text_of(segment, symbol.type)
			}
		}
	}
	return ""
}
