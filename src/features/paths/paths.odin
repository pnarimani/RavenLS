package paths

import "../../index"
import "../../lsp"
import "../../request"
import "../../workspace"
import "core:os"
import "core:strings"

FEATURE := request.Feature {
	completion = {complete = complete_paths, trigger_characters = TRIGGERS},
}

@(private)
TRIGGERS := []string{"\"", "/", ":"}

@(private)
LIBRARY_EXTENSIONS :: []string{".a", ".asm", ".dll", ".dylib", ".framework", ".lib", ".o", ".obj", ".S", ".s", ".so", ".tbd", ".wasm"}

@(private)
Search :: struct {
	ctx:       ^request.Context,
	place:     Place,
	directory: string,
	typed:     string,
	items:     [dynamic]lsp.Completion_Item,
}

@(private)
complete_paths :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	cursor := request.offset_at(ctx, params.position)
	place := find_place(ctx.file, cursor)
	if place.use == .None {
		return {}
	}
	search := Search {
		ctx       = ctx,
		place     = place,
		directory = workspace.directory_of(ctx.file.path),
		typed     = ctx.file.text[place.start:cursor],
		items     = make([dynamic]lsp.Completion_Item),
	}
	colon := strings.index_byte(search.typed, ':')
	if colon < 0 && !strings.contains_rune(search.typed, '/') {
		add_collections(&search)
	}
	if place.use == .Import {
		add_packages(&search, colon)
	} else if colon < 0 || search.typed[:colon] != "system" {
		add_files(&search, colon)
	}
	return {is_incomplete = place.use == .Import && colon < 0, items = search.items[:]}
}

@(private)
add_collections :: proc(search: ^Search) {
	range := request.range_of(search.ctx, search.ctx.file, search.place.start, search.place.end)
	if search.place.use == .Library && has_prefix("system:", search.typed) {
		add(search, "system:", .Module, range, "0", "libraries of the operating system")
	}
	for collection in search.ctx.view.settings.collections {
		if search.place.use != .Import {
			switch collection.name {
			case "base", "core", "vendor":
				continue
			}
		}
		label := strings.concatenate({collection.name, ":"})
		if has_prefix(label, search.typed) {
			add(search, label, .Module, range, "0", strings.clone(collection.path))
		}
	}
}

@(private)
add_packages :: proc(search: ^Search, colon: int) {
	if search.ctx.view.index == nil {
		return
	}
	collection := search.typed[:colon + 1]
	range := request.range_of(search.ctx, search.ctx.file, search.place.start + len(collection), search.place.end)
	typed := search.typed[len(collection):]
	for pkg, i in index.packages(search.ctx.view.index, collection, context.temp_allocator) {
		if i % 256 == 0 && request.is_cancelled(search.ctx) {
			return
		}
		if !pkg.is_for_target || pkg.directory == search.directory {
			continue
		}
		if collection != "" {
			if strings.has_prefix(pkg.import_path, collection) && matches(pkg.import_path[len(collection):], typed) {
				add(search, pkg.import_path[len(collection):], .Module, range, "1", detail_of(pkg))
			}
			continue
		}
		if pkg.is_in_workspace {
			if path := relative_path(search.directory, pkg.directory); matches(path, typed) && (typed != "" || pkg.import_path == "") {
				add(search, path, .Module, range, "1", detail_of(pkg))
			}
		}
		if typed != "" && pkg.import_path != "" && has_prefix(pkg.import_name, typed) {
			add(search, pkg.import_path, .Module, range, "2", detail_of(pkg), pkg.import_name)
		}
	}
}

@(private)
detail_of :: proc(pkg: index.Package) -> string {
	return strings.concatenate({"package ", pkg.name})
}

@(private)
add_files :: proc(search: ^Search, colon: int) {
	last := max(strings.last_index_byte(search.typed, '/'), colon)
	parent, segment := search.typed[:last + 1], search.typed[last + 1:]
	directory := search.directory
	if parent != "" {
		if search.place.use == .Library && os.is_absolute_path(parent) {
			return
		}
		is_known: bool
		directory, is_known = workspace.resolve_import(search.ctx.view.settings, search.directory, parent, context.temp_allocator)
		if !is_known {
			return
		}
	}
	start := search.place.start + len(parent)
	end := search.place.end
	if slash := strings.index_byte(search.ctx.file.text[start:end], '/'); slash >= 0 {
		end = start + slash + (0 if search.place.use == .Directory else 1)
	}
	folder_range := request.range_of(search.ctx, search.ctx.file, start, end)
	if (parent == "" || strings.has_suffix(parent, "../")) && has_prefix("../", segment) {
		add(search, "../", .Folder, folder_range, "3")
	}
	entries, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	for entry in entries {
		if !has_prefix(entry.name, segment) || entry.name[0] == '.' && !strings.has_prefix(segment, ".") || !can_be_written(entry.name) {
			continue
		}
		is_folder := entry.type == .Directory
		if entry.type == .Symlink {
			path, _ := os.join_path({directory, entry.name}, context.temp_allocator)
			is_folder = os.is_directory(path)
		}
		is_library := is_library_name(entry.name)
		switch {
		case search.place.use == .Library && is_library:
			add(search, strings.clone(entry.name), .File, request.range_of(search.ctx, search.ctx.file, start, search.place.end), "1")
		case is_folder && search.place.use == .Directory:
			add(search, strings.clone(entry.name), .Folder, folder_range, "1")
		case is_folder:
			add(search, strings.concatenate({entry.name, "/"}), .Folder, folder_range, "2")
		case search.place.use == .File:
			add(search, strings.clone(entry.name), .File, request.range_of(search.ctx, search.ctx.file, start, search.place.end), "1")
		}
	}
}

@(private)
add :: proc(search: ^Search, label: string, kind: lsp.Completion_Item_Kind, range: lsp.Range, order: string, detail := "", filter := "") {
	append(&search.items, lsp.Completion_Item {
		label       = label,
		kind        = kind,
		detail      = detail,
		sort_text   = strings.concatenate({order, label}),
		filter_text = filter,
		text_edit   = lsp.Text_Edit{range, label},
	})
}

@(private)
matches :: proc(path, typed: string) -> bool {
	if has_prefix(path, typed) {
		return true
	}
	for i in 0 ..< len(path) {
		if path[i] == '/' && has_prefix(path[i + 1:], typed) {
			return true
		}
	}
	return false
}

@(private)
has_prefix :: proc(name, prefix: string) -> bool {
	return len(prefix) <= len(name) && strings.equal_fold(name[:len(prefix)], prefix)
}

@(private)
relative_path :: proc(from, to: string) -> string {
	shared := 0
	for i in 0 ..= min(len(from), len(to)) {
		is_end_of_from := i == len(from) || is_slash(from[i])
		is_end_of_to := i == len(to) || is_slash(to[i])
		if is_end_of_from && is_end_of_to {
			shared = i
		}
		if i == len(from) || i == len(to) || from[i] != to[i] {
			break
		}
	}
	path := strings.builder_make()
	for i in shared ..< len(from) {
		if is_slash(from[i]) {
			strings.write_string(&path, "../")
		}
	}
	for i in shared ..< len(to) {
		if !is_slash(to[i]) {
			strings.write_byte(&path, to[i])
		} else if i > shared {
			strings.write_byte(&path, '/')
		}
	}
	return strings.trim_right(strings.to_string(path), "/")
}

@(private)
is_slash :: proc(character: byte) -> bool {
	return character == '/' || character == '\\'
}

@(private)
is_library_name :: proc(name: string) -> bool {
	extension := os.ext(name)
	for known in LIBRARY_EXTENSIONS {
		if extension == known {
			return true
		}
	}
	return false
}

@(private)
can_be_written :: proc(name: string) -> bool {
	for i in 0 ..< len(name) {
		switch name[i] {
		case 0 ..< ' ', '"', '\\', '`':
			return false
		}
	}
	return true
}
