package paths

import "../../files"
import "../../index"
import "../../lsp"
import "../../request"
import "../../trace"
import "../../workspace"
import "core:fmt"
import "core:os"
import "core:strings"

FEATURE := request.Feature {
	completion = {complete = complete_paths, trigger_characters = TRIGGERS},
}

@(private)
TRIGGERS := []string{"\"", "/", ":"}

@(private)
HERE :: "./"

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
		directory = files.directory_in_editor(ctx.view.root.store, ctx.view.settings, ctx.file),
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
	is_below := strings.has_prefix(typed, HERE)
	if is_below {
		typed = typed[len(HERE):]
		range = request.range_of(search.ctx, search.ctx.file, search.place.start + len(HERE), search.place.end)
	}
	own_directory := workspace.directory_of(search.ctx.file.path)
	for pkg, i in index.packages(search.ctx.view.index, collection, context.temp_allocator) {
		if i % 256 == 0 && request.is_cancelled(search.ctx) {
			return
		}
		if !pkg.is_for_target || pkg.directory == own_directory {
			continue
		}
		if collection != "" {
			if strings.has_prefix(pkg.import_path, collection) && matches(pkg.import_path[len(collection):], typed) {
				add_package(search, pkg, pkg.import_path[len(collection):], typed, range, "1")
			}
			continue
		}
		if pkg.is_in_workspace {
			if path, is_reachable := workspace.relative_path(search.directory, pkg.link if pkg.link != "" else pkg.directory); is_reachable && matches(path, typed) && !(is_below && strings.has_prefix(path, "../")) && (typed != "" || pkg.import_path == "") {
				add_package(search, pkg, path, typed, range, "1")
			}
		}
		if typed != "" && pkg.import_path != "" && !is_below && has_prefix(pkg.import_name, typed) {
			add_package(search, pkg, pkg.import_path, typed, range, "2", pkg.import_name)
		}
	}
}

@(private)
add_package :: proc(search: ^Search, pkg: index.Package, path, typed: string, range: lsp.Range, order: string, filter := "") {
	order := order
	if typed != "" {
		distance := 0 if has_prefix(path, typed) else 1
		if filter != "" {
			distance = request.place_of_import(path)
		}
		order = fmt.aprintf("%s%d%03d", order, distance, min(len(path), 999), allocator = context.temp_allocator)
	}
	add(search, path, .Module, range, order, strings.concatenate({"package ", pkg.name}), filter)
	if pkg.import_name == "" && !search.place.has_name {
		quote := search.place.start - 1
		edits := make([]lsp.Text_Edit, 1)
		edits[0] = {request.range_of(search.ctx, search.ctx.file, quote, quote), strings.concatenate({pkg.name, " "})}
		search.items[len(search.items) - 1].additional_text_edits = edits
	}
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
	trace.count(.Lists)
	entries, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	for entry in entries {
		if !has_prefix(entry.name, segment) || entry.name[0] == '.' && !strings.has_prefix(segment, ".") || !can_be_written(entry.name) {
			continue
		}
		is_folder := entry.type == .Directory
		if entry.type == .Symlink {
			path, _ := os.join_path({directory, entry.name}, context.temp_allocator)
			trace.count(.Stats)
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
