package index

import "../arenas"
import "../trace"
import "../workspace"
import "core:fmt"
import "core:hash/xxhash"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"

@(private = "file")
FORMAT :: 1

@(private = "file")
LAYOUT :: [?]int{size_of(Symbol), size_of(File), size_of(Package_Row), size_of(Keyed_Symbol), size_of(Promotion), size_of(Name_Shape), size_of(Keyed_File)}

describe_group :: proc(settings: ^workspace.Settings, group: string, sources: []Source, allocator := context.allocator) -> []byte {
	trace.zone("index: describe group", group)
	out := make([dynamic]byte, allocator)
	put_value(&out, u64(FORMAT))
	layout := LAYOUT
	put(&out, layout[:])
	put_text(&out, ODIN_VERSION)
	put_text(&out, group)
	put_text(&out, settings.target.name)
	put_value(&out, settings.target.os)
	put_value(&out, settings.target.arch)
	put_value(&out, settings.target.subtarget)
	for define in settings.defines {
		put_text(&out, define.name)
		put_text(&out, define.value)
	}
	for flag in settings.check_flags {
		put_text(&out, flag)
	}
	for collection in settings.collections {
		if workspace.is_inside(collection.path, group) || workspace.is_inside(group, collection.path) {
			put_text(&out, collection.name)
			put_text(&out, collection.path)
		}
	}
	ordered := slice.clone(sources, context.temp_allocator)
	slice.sort_by(ordered, proc(a, b: Source) -> bool {
		return a.path < b.path
	})
	for source in ordered {
		trace.count(.Stats)
		info, error := os.stat(source.path, context.temp_allocator)
		put_text(&out, source.path)
		put_value(&out, i64(info.size) if error == nil else -1)
		put_value(&out, info.modification_time._nsec if error == nil else 0)
	}
	return out[:]
}

load_group :: proc(pool: ^arenas.Pool, cache, group: string, description: []byte, allocator := context.allocator) -> (segments: []^Segment, ok: bool) {
	trace.zone("index: load group", group)
	folder := folder_of(cache, group)
	manifest, error := os.read_entire_file(join({folder, "manifest"}), context.temp_allocator)
	if error != nil || !strings.has_prefix(string(manifest), string(description)) {
		return nil, false
	}
	rest := manifest[len(description):]
	hashes: []u64
	take(&rest, &hashes, context.temp_allocator) or_return
	found := make([dynamic]^Segment, allocator)
	defer if !ok {
		for segment in found {
			release_segment(segment)
		}
		delete(found)
	}
	for hash, i in hashes {
		content, problem := os.read_entire_file(join({folder, fmt.tprintf("segment_%d", i)}), context.temp_allocator)
		if problem != nil || xxhash.XXH3_64(content) != hash {
			return nil, false
		}
		append(&found, read_segment(pool, content) or_return)
	}
	return found[:], true
}

store_group :: proc(cache, group: string, description: []byte, segments: []^Segment) {
	trace.zone("index: store group", group)
	folder := folder_of(cache, group)
	staging := fmt.tprintf("%s.%d", folder, os.get_pid())
	if os.make_directory_all(staging) != nil {
		return
	}
	defer os.remove_all(staging)
	manifest := slice.clone_to_dynamic(description, context.temp_allocator)
	hashes := make([]u64, len(segments), context.temp_allocator)
	for segment, i in segments {
		content := write_segment(segment, context.temp_allocator)
		hashes[i] = xxhash.XXH3_64(content)
		if os.write_entire_file(join({staging, fmt.tprintf("segment_%d", i)}), content) != nil {
			return
		}
	}
	put(&manifest, hashes)
	if os.write_entire_file(join({staging, "manifest"}), manifest[:]) != nil {
		return
	}
	os.remove_all(folder)
	os.rename(staging, folder)
}

@(private = "file")
folder_of :: proc(cache, group: string) -> string {
	return join({cache, fmt.tprintf("%016x", xxhash.XXH3_64(transmute([]byte)group))})
}

@(private = "file")
join :: proc(parts: []string) -> string {
	joined, _ := os.join_path(parts, context.temp_allocator)
	return joined
}

@(private = "file")
write_segment :: proc(segment: ^Segment, allocator := context.allocator) -> []byte {
	out := make([dynamic]byte, allocator)
	put(&out, segment.characters)
	put(&out, segment.string_ends)
	put(&out, segment.packages)
	put(&out, segment.files)
	put(&out, segment.files_by_path)
	put(&out, segment.entries)
	put(&out, segment.filters)
	put(&out, segment.names)
	put(&out, segment.letters)
	put(&out, segment.name_shapes)
	for names in segment.by_initial {
		put(&out, names)
	}
	put(&out, segment.first_symbols)
	put(&out, segment.symbols)
	put(&out, segment.receivers)
	put(&out, segment.receiver_filter)
	put(&out, segment.links)
	put(&out, segment.link_filter)
	put(&out, segment.promotions)
	put(&out, segment.package_keys)
	put(&out, segment.imports)
	put(&out, segment.import_filter)
	put_value(&out, segment.has_workspace_files)
	return out[:]
}

@(private = "file")
read_segment :: proc(pool: ^arenas.Pool, content: []byte) -> (segment: ^Segment, ok: bool) {
	arena := arenas.acquire(pool)
	defer if !ok {
		arenas.release(pool, arena)
	}
	allocator := virtual.arena_allocator(arena)
	read := new(Segment, allocator)
	read.arena = arena
	read.pool = pool
	read.reference_count = 1
	rest := content
	take(&rest, &read.characters, allocator) or_return
	take(&rest, &read.string_ends, allocator) or_return
	take(&rest, &read.packages, allocator) or_return
	take(&rest, &read.files, allocator) or_return
	take(&rest, &read.files_by_path, allocator) or_return
	take(&rest, &read.entries, allocator) or_return
	take(&rest, &read.filters, allocator) or_return
	take(&rest, &read.names, allocator) or_return
	take(&rest, &read.letters, allocator) or_return
	take(&rest, &read.name_shapes, allocator) or_return
	for &names in read.by_initial {
		take(&rest, &names, allocator) or_return
	}
	take(&rest, &read.first_symbols, allocator) or_return
	take(&rest, &read.symbols, allocator) or_return
	take(&rest, &read.receivers, allocator) or_return
	take(&rest, &read.receiver_filter, allocator) or_return
	take(&rest, &read.links, allocator) or_return
	take(&rest, &read.link_filter, allocator) or_return
	take(&rest, &read.promotions, allocator) or_return
	take(&rest, &read.package_keys, allocator) or_return
	take(&rest, &read.imports, allocator) or_return
	take(&rest, &read.import_filter, allocator) or_return
	take_value(&rest, &read.has_workspace_files) or_return
	return read, len(rest) == 0
}

@(private = "file")
put_value :: proc(out: ^[dynamic]byte, value: $T) {
	copied := value
	append(out, ..slice.bytes_from_ptr(&copied, size_of(T)))
}

@(private = "file")
put :: proc(out: ^[dynamic]byte, values: []$T) {
	put_value(out, u64(len(values)))
	append(out, ..slice.to_bytes(values))
}

@(private = "file")
put_text :: proc(out: ^[dynamic]byte, text: string) {
	put(out, transmute([]byte)text)
}

@(private = "file")
take_value :: proc(rest: ^[]byte, value: ^$T) -> bool {
	if len(rest) < size_of(T) {
		return false
	}
	copy(slice.bytes_from_ptr(value, size_of(T)), rest^)
	rest^ = rest[size_of(T):]
	return true
}

@(private = "file")
take :: proc(rest: ^[]byte, values: ^[]$T, allocator := context.allocator) -> bool {
	count: u64
	take_value(rest, &count) or_return
	if count > u64(len(rest) / max(size_of(T), 1)) {
		return false
	}
	values^ = make([]T, int(count), allocator)
	copy(slice.to_bytes(values^), rest^)
	rest^ = rest[int(count) * size_of(T):]
	return true
}
