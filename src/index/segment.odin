package index

import "base:intrinsics"
import "../arenas"
import "../text"
import "../trace"
import "core:mem/virtual"
import "core:slice"
import "core:strings"
import "core:sync"

@(private)
String_Id :: distinct u32
@(private)
Name_Id :: distinct u32
@(private)
Symbol_Id :: distinct u32
@(private)
File_Id :: distinct u32
@(private)
Package_Id :: distinct u32

@(private)
NO_STRING :: String_Id(0)

@(private)
Symbol :: struct {
	name:        Name_Id,
	signature:   String_Id,
	type:        String_Id,
	file:        File_Id,
	start, end:  u32,
	name_start:  u32,
	line:        u32,
	column:      u32,
	utf16:       u32,
	flags:       Flags,
	kind:        Kind,
}

@(private)
File :: struct {
	path:        String_Id,
	pkg:         Package_Id,
	first_entry: u32,
	entry_count: u32,
	length:      u32,

	first_filter:  u32,
	filter_length: u32,
	is_active:     bool,
	is_generic:    bool,
	pauses:        bool,

	redeclared: Names,
}

@(private)
Package_Row :: struct {
	name:            String_Id,
	import_path:     String_Id,
	directory:       String_Id,
	link:            String_Id,
	is_in_workspace: bool,
	is_outside:      bool,
}

@(private)
Keyed_Symbol :: struct {
	key:    u64,
	symbol: Symbol_Id,
}

@(private)
Promotion :: struct {
	owner: Symbol_Id,
	type:  String_Id,
}

Segment :: struct {
	characters:      []byte,
	string_ends:     []u32,
	packages:        []Package_Row,
	files:           []File,
	files_by_path:   []File_Id,
	entries:         []Symbol_Id,
	filters:         []u64,
	names:           []String_Id,
	letters:         []u64,
	name_shapes:     []Name_Shape,
	by_initial:      [64][]Name_Id,
	first_symbols:   []Symbol_Id,
	symbols:         []Symbol,
	receivers:       []Keyed_Symbol,
	receiver_filter: []u64,
	links:           []Keyed_Symbol,
	link_filter:     []u64,
	promotions:      []Promotion,
	package_keys:    []u64,
	imports:         []Keyed_File,
	import_filter:   []u64,
	arena:           ^virtual.Arena,
	pool:            ^arenas.Pool,
	reference_count: int,

	has_workspace_files: bool,
	is_patch:            bool,
}

create_segment :: proc(pool: ^arenas.Pool, drafts: []Draft) -> ^Segment {
	trace.zone("index: create segment")
	trace.begin("index: settle types")
	settle_types(drafts)
	trace.end()
	symbol_count := 0
	for draft in drafts {
		symbol_count += len(draft.declarations)
	}
	trace.note("index: symbols", symbol_count)
	trace.begin("index: intern names")
	strings_seen := begin_strings(symbol_count)
	arena := arenas.acquire(pool)
	allocator := virtual.arena_allocator(arena)
	segment := new(Segment, allocator)
	segment.arena = arena
	segment.pool = pool
	segment.reference_count = 1
	segment.files = make([]File, len(drafts), allocator)
	segment.entries = make([]Symbol_Id, symbol_count, allocator)
	segment.symbols = make([]Symbol, symbol_count, allocator)

	names := make([dynamic]string, 0, symbol_count, context.temp_allocator)
	name_numbers := make([]u32, symbol_count, context.temp_allocator)
	number_of_name := make(map[string]u32, symbol_count, context.temp_allocator)
	packages := make([dynamic]Package_Row, context.temp_allocator)
	filters := make([dynamic]u64, context.temp_allocator)
	imports := make([dynamic]Keyed_File, context.temp_allocator)
	entry := 0
	for draft, i in drafts {
		segment.files[i] = {
			path          = intern(&strings_seen, draft.path),
			pkg           = package_row(&packages, &strings_seen, draft),
			first_entry   = u32(entry),
			entry_count   = u32(len(draft.declarations)),
			length        = draft.length,
			first_filter  = u32(len(filters)),
			filter_length = u32(len(draft.filter)),
			is_active     = draft.is_active,
			is_generic    = draft.is_generic,
			pauses        = draft.pauses,
			redeclared    = draft.redeclared,
		}
		append(&filters, ..draft.filter)
		for key in draft.imports {
			append(&imports, Keyed_File{key, File_Id(i)})
		}
		for declaration in draft.declarations {
			number, is_known := number_of_name[declaration.name]
			if !is_known {
				number = u32(len(names))
				number_of_name[declaration.name] = number
				append(&names, declaration.name)
			}
			name_numbers[entry] = number
			entry += 1
		}
	}
	segment.filters = slice.clone(filters[:], allocator)
	segment.packages = slice.clone(packages[:], allocator)
	segment.package_keys = make([]u64, len(packages), allocator)
	for row, i in segment.packages {
		segment.has_workspace_files ||= row.is_in_workspace
		segment.package_keys[i] = hash_text(text_in(&strings_seen, row.directory))
	}
	trace.end()
	trace.begin("index: sort imports")
	sort_imports(imports[:])
	segment.imports = slice.clone(imports[:], allocator)
	segment.import_filter = filter_of_keys(imports[:], allocator)

	trace.end()
	trace.begin("index: rank names")
	ranks := rank_names(segment, names[:], &strings_seen, allocator)
	trace.end()
	trace.begin("index: place symbols")
	place_symbols(segment, name_numbers, ranks, allocator)
	trace.end()
	trace.begin("index: intern symbols")
	receivers := make([dynamic]Keyed_Symbol, 0, symbol_count, context.temp_allocator)
	links := make([dynamic]Keyed_Symbol, context.temp_allocator)
	promotions := make([dynamic]Promotion, context.temp_allocator)
	entry = 0
	for draft, i in drafts {
		first_entry := entry
		for declaration in draft.declarations {
			segment.symbols[segment.entries[entry]] = {
				name       = ranks[name_numbers[entry]],
				signature  = intern(&strings_seen, declaration.signature),
				type       = intern(&strings_seen, declaration.type),
				file       = File_Id(i),
				start      = declaration.start,
				end        = declaration.end,
				name_start = declaration.name_start,
				line       = declaration.line,
				column     = declaration.column,
				utf16      = declaration.utf16,
				flags      = declaration.flags,
				kind       = declaration.kind,
			}
			if declaration.type != "" && declaration.kind == .Procedure {
				append(&receivers, Keyed_Symbol{shape_key(declaration.type), segment.entries[entry]})
			}
			if declaration.type != "" && .Renames in declaration.flags {
				append(&links, Keyed_Symbol{hash_text(declaration.type), segment.entries[entry]})
			}
			entry += 1
		}
		for link in draft.links {
			append(&links, Keyed_Symbol{link.key, segment.entries[first_entry + link.owner]})
		}
		for link in draft.promotions {
			append(&promotions, Promotion{segment.entries[first_entry + link.owner], intern(&strings_seen, link.type)})
		}
	}
	trace.end()
	trace.zone("index: sort keys")
	sort_by_key(receivers[:])
	sort_by_key(links[:])
	slice.sort_by(promotions[:], proc(a, b: Promotion) -> bool {
		return a.owner < b.owner
	})
	segment.receivers = slice.clone(receivers[:], allocator)
	segment.receiver_filter = filter_of_keys(receivers[:], allocator)
	segment.links = slice.clone(links[:], allocator)
	segment.link_filter = filter_of_keys(links[:], allocator)
	segment.promotions = slice.clone(promotions[:], allocator)
	segment.files_by_path = sort_files(&strings_seen, segment.files, allocator)
	segment.characters = slice.clone(strings_seen.characters[:], allocator)
	segment.string_ends = slice.clone(strings_seen.ends[:], allocator)
	return segment
}

retain_segment :: proc(segment: ^Segment) -> ^Segment {
	sync.atomic_add(&segment.reference_count, 1)
	return segment
}

release_segment :: proc(segment: ^Segment) {
	if sync.atomic_sub(&segment.reference_count, 1) == 1 {
		arenas.release(segment.pool, segment.arena)
	}
}

@(private)
text_of :: #force_inline proc(segment: ^Segment, id: String_Id) -> string #no_bounds_check {
	start := segment.string_ends[id - 1] if id > 0 else 0
	return string(segment.characters[start:segment.string_ends[id]])
}

@(private)
declaration_of :: proc(segment: ^Segment, id: Symbol_Id) -> Declaration {
	symbol := segment.symbols[id]
	file := segment.files[symbol.file]
	pkg := package_of(segment, file.pkg)
	pkg.is_for_target = true
	return {
		name = text_of(segment, segment.names[symbol.name]),
		signature = text_of(segment, symbol.signature),
		type = text_of(segment, symbol.type),
		kind = symbol.kind,
		flags = symbol.flags,
		pkg = pkg,
		path = text_of(segment, file.path),
		start = int(symbol.start),
		end = int(symbol.end),
		name_start = int(symbol.name_start),
		line = symbol.line,
		column = {.Utf8 = symbol.column, .Utf16 = symbol.utf16},
	}
}

@(private)
package_of :: proc(segment: ^Segment, id: Package_Id) -> Package {
	row := segment.packages[id]
	directory, link, import_path := text_of(segment, row.directory), text_of(segment, row.link), text_of(segment, row.import_path)
	return {
		name            = text_of(segment, row.name),
		import_name     = import_name_of(link if link != "" else directory, import_path),
		import_path     = import_path,
		directory       = directory,
		link            = link,
		is_in_workspace = row.is_in_workspace,
		is_outside      = row.is_outside,
	}
}

@(private)
compare_names :: proc(a, b: string) -> slice.Ordering #no_bounds_check {
	shared := min(len(a), len(b))
	for i in 0 ..< shared {
		x, y := fold(a[i]), fold(b[i])
		if x != y {
			return .Less if x < y else .Greater
		}
	}
	if len(a) != len(b) {
		return .Less if len(a) < len(b) else .Greater
	}
	return slice.Ordering(strings.compare(a, b))
}

@(private)
fold :: #force_inline proc "contextless" (character: byte) -> byte {
	return character + 32 if character >= 'A' && character <= 'Z' else character
}

@(private = "file")
sort_files :: proc(table: ^String_Table, files: []File, allocator := context.allocator) -> []File_Id {
	Path :: struct {
		path: string,
		id:   File_Id,
	}
	paths := make([]Path, len(files), context.temp_allocator)
	for file, i in files {
		paths[i] = {text_in(table, file.path), File_Id(i)}
	}
	slice.sort_by(paths, proc(a, b: Path) -> bool {
		return a.path < b.path
	})
	sorted := make([]File_Id, len(files), allocator)
	for path, i in paths {
		sorted[i] = path.id
	}
	return sorted
}

@(private = "file")
package_row :: proc(packages: ^[dynamic]Package_Row, strings_seen: ^String_Table, draft: Draft) -> Package_Id {
	directory := intern(strings_seen, draft.place.directory)
	#reverse for &row, i in packages {
		if row.directory == directory {
			if row.name == NO_STRING {
				row.name = intern(strings_seen, draft.package_name)
			}
			return Package_Id(i)
		}
	}
	append(packages, Package_Row{intern(strings_seen, draft.package_name), intern(strings_seen, draft.place.import_path), directory, intern(strings_seen, draft.place.link), draft.place.is_in_workspace, draft.place.is_outside})
	return Package_Id(len(packages) - 1)
}

@(private = "file")
text_in :: proc(table: ^String_Table, id: String_Id) -> string {
	start := table.ends[id - 1] if id > 0 else 0
	return string(table.characters[start:table.ends[id]])
}

@(private = "file")
rank_names :: proc(segment: ^Segment, names: []string, strings_seen: ^String_Table, allocator := context.allocator) -> []Name_Id {
	Numbered_Name :: struct {
		name:   string,
		number: u32,
	}
	sorted := make([]Numbered_Name, len(names), context.temp_allocator)
	for name, i in names {
		sorted[i] = {name, u32(i)}
	}
	slice.sort_by(sorted, proc(a, b: Numbered_Name) -> bool {
		return compare_names(a.name, b.name) == .Less
	})
	segment.names = make([]String_Id, len(names), allocator)
	segment.letters = make([]u64, len(names), allocator)
	segment.name_shapes = make([]Name_Shape, len(names), allocator)
	ranks := make([]Name_Id, len(names), context.temp_allocator)
	for entry, rank in sorted {
		segment.names[rank] = intern(strings_seen, entry.name)
		segment.letters[rank] = letters_in(entry.name)
		segment.name_shapes[rank] = shape_of_name(entry.name)
		ranks[entry.number] = Name_Id(rank)
	}
	list_initials(segment, allocator)
	return ranks
}

@(private = "file")
list_initials :: proc(segment: ^Segment, allocator := context.allocator) {
	counts: [64]int
	for &shape in segment.name_shapes {
		for initials := initials_of(&shape); initials != 0; initials &= initials - 1 {
			counts[intrinsics.count_trailing_zeros(initials)] += 1
		}
	}
	for count, initial in counts {
		segment.by_initial[initial] = make([]Name_Id, count, allocator)
	}
	filled: [64]int
	for &shape, id in segment.name_shapes {
		for initials := initials_of(&shape); initials != 0; initials &= initials - 1 {
			initial := intrinsics.count_trailing_zeros(initials)
			segment.by_initial[initial][filled[initial]] = Name_Id(id)
			filled[initial] += 1
		}
	}
}

@(private = "file")
initials_of :: proc(shape: ^Name_Shape) -> u64 {
	return shape.word_starts | letter_bit(shape.first_letter)
}

@(private = "file")
place_symbols :: proc(segment: ^Segment, name_numbers: []u32, ranks: []Name_Id, allocator := context.allocator) {
	segment.first_symbols = make([]Symbol_Id, len(ranks) + 1, allocator)
	for number in name_numbers {
		segment.first_symbols[ranks[number] + 1] += 1
	}
	for i in 1 ..< len(segment.first_symbols) {
		segment.first_symbols[i] += segment.first_symbols[i - 1]
	}
	next := slice.clone(segment.first_symbols, context.temp_allocator)
	for number, entry in name_numbers {
		rank := ranks[number]
		segment.entries[entry] = next[rank]
		next[rank] += 1
	}
}

@(private)
String_Table :: struct {
	ids:        map[string]String_Id,
	characters: [dynamic]byte,
	ends:       [dynamic]u32,
}

@(private)
begin_strings :: proc(expected: int) -> (table: String_Table) {
	table.ids = make(map[string]String_Id, expected * 2, context.temp_allocator)
	table.characters = make([dynamic]byte, 0, expected * 32, context.temp_allocator)
	table.ends = make([dynamic]u32, 0, expected * 2, context.temp_allocator)
	intern(&table, "")
	return
}

@(private)
intern :: proc(table: ^String_Table, content: string) -> String_Id {
	if id, is_known := table.ids[content]; is_known {
		return id
	}
	id := String_Id(len(table.ends))
	append(&table.characters, content)
	append(&table.ends, u32(len(table.characters)))
	table.ids[content] = id
	return id
}

#assert(size_of(Symbol) == 44)

#assert(len(text.Encoding) == 2)
