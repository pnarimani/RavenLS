package request

import "../files"
import "../index"
import "../lsp"
import "../syntax"
import "../text"
import "../workspace"
import "core:odin/ast"
import "core:slice"
import "core:strings"

group_of_import :: proc(path: string) -> int {
	place := place_of_import(path)
	return 0 if place == 1 else place
}

place_of_import :: proc(path: string) -> int {
	colon := strings.index_byte(path, ':')
	if colon < 0 {
		return 4
	}
	switch path[:colon] {
	case "base":
		return 0
	case "core":
		return 1
	case "vendor":
		return 2
	}
	return 3
}

is_import_before :: proc(a, b: string) -> bool {
	a_place, b_place := place_of_import(a), place_of_import(b)
	return a_place < b_place || a_place == b_place && a < b
}

New_Import :: struct {
	path:  string,
	alias: string,
}

use_import :: proc(ctx: ^Context, file: ^syntax.File, directory: string) -> (name: string, edits: []lsp.Text_Edit) {
	names: []string
	names, edits = use_imports(ctx, file, {directory})
	return names[0], edits
}

use_imports :: proc(ctx: ^Context, file: ^syntax.File, directories: []string) -> (names: []string, edits: []lsp.Text_Edit) {
	names = make([]string, len(directories))
	used := read_import_names(ctx, file)
	wanted := make([dynamic]New_Import, context.temp_allocator)
	for directory, i in directories {
		if directory not_in used.known {
			pkg := find_package(ctx, directory) or_continue
			name, needed := name_new_import(ctx, file, &used, pkg) or_continue
			used.taken[name] = true
			used.known[directory] = name
			append(&wanted, needed)
		}
		names[i] = used.known[directory]
	}
	return names, add_imports(ctx, file, wanted[:])
}

Import_Names :: struct {
	taken: map[string]bool,
	known: map[string]string,
}

read_import_names :: proc(ctx: ^Context, file: ^syntax.File) -> (used: Import_Names) {
	used.taken = names_at_top_level(ctx, file)
	used.known = make(map[string]string, context.temp_allocator)
	own_directory := files.directory_in_editor(ctx.view.root.store, ctx.view.settings, file, context.temp_allocator)
	for imported in syntax.list_imports(file, context.temp_allocator) {
		name := imported.alias if imported.alias != "" else index.import_name_of("", imported.path)
		if name == "" || name == "_" || imported.path == "" {
			continue
		}
		used.taken[name] = true
		if directory, is_resolved := workspace.resolve_path(ctx.view.settings, own_directory, imported.path, context.temp_allocator); is_resolved && directory not_in used.known {
			used.known[directory] = name
		}
	}
	return
}

name_new_import :: proc(ctx: ^Context, file: ^syntax.File, used: ^Import_Names, pkg: index.Package) -> (name: string, needed: New_Import, ok: bool) {
	path := path_to_package(ctx, file, pkg) or_return
	name = pkg.import_name if pkg.import_name != "" else pkg.name
	if name in used.taken {
		name = strings.concatenate({qualifier_of(pkg.import_path if pkg.import_path != "" else pkg.directory), "_", name})
	}
	return name, {path, name if name != pkg.import_name else ""}, true
}

path_to_package :: proc(ctx: ^Context, file: ^syntax.File, pkg: index.Package) -> (path: string, ok: bool) {
	if pkg.import_path != "" {
		return pkg.import_path, true
	}
	own_directory := files.directory_in_editor(ctx.view.root.store, ctx.view.settings, file, context.temp_allocator)
	return workspace.relative_path(own_directory, pkg.link if pkg.link != "" else pkg.directory)
}

@(private = "file")
find_package :: proc(ctx: ^Context, directory: string) -> (pkg: index.Package, ok: bool) {
	if ctx.view.index == nil {
		return
	}
	return index.find_package(ctx.view.index, directory)
}

@(private = "file")
names_at_top_level :: proc(ctx: ^Context, file: ^syntax.File) -> map[string]bool {
	names := make(map[string]bool, context.temp_allocator)
	for statement in syntax.tree(file).decls {
		#partial switch declaration in statement.derived {
		case ^ast.Value_Decl:
			for name in declaration.names {
				if ident, is_ident := name.derived.(^ast.Ident); is_ident {
					names[ident.name] = true
				}
			}
		case ^ast.Foreign_Import_Decl:
			if declaration.name != nil {
				names[declaration.name.name] = true
			}
		}
	}
	if ctx.view.index != nil {
		for declaration in index.declarations_in_package(ctx.view.index, workspace.directory_of(file.path), context.temp_allocator) {
			if .File_Private not_in declaration.flags && declaration.path != file.path {
				names[declaration.name] = true
			}
		}
	}
	return names
}

@(private = "file")
qualifier_of :: proc(path: string) -> string {
	end := max(strings.last_index_any(path, `:/\`), 0)
	outer := index.import_name_of("", path[:end])
	return outer if outer != "" else "other"
}

add_import :: proc(ctx: ^Context, file: ^syntax.File, path: string, alias := "") -> (edit: lsp.Text_Edit, ok: bool) {
	edits := add_imports(ctx, file, {{path, alias}})
	if len(edits) == 0 {
		return
	}
	return edits[0], true
}

add_imports :: proc(ctx: ^Context, file: ^syntax.File, wanted: []New_Import) -> []lsp.Text_Edit {
	if len(wanted) == 0 {
		return nil
	}
	sorted := slice.clone(wanted, context.temp_allocator)
	slice.sort_by(sorted, proc(a, b: New_Import) -> bool {
		return is_import_before(a.path, b.path)
	})
	newline := syntax.newline_of(file)
	imported := make([dynamic]syntax.Import, context.temp_allocator)
	for candidate in syntax.list_imports(file, context.temp_allocator) {
		if candidate.path != "" {
			append(&imported, candidate)
		}
	}
	if len(imported) == 0 {
		return add_first_imports(ctx, file, sorted, newline)
	}
	edits := make([dynamic]lsp.Text_Edit)
	last_offset := -1
	for item in sorted {
		line := write_import(item)
		next, is_before := find_neighbour(imported[:], item.path)
		offset := next.end if next.ends_line else next.end_of_path
		added := []string{newline, line}
		if is_before && next.starts_line {
			is_below_heading := next.has_heading && group_of_import(next.path) == group_of_import(item.path)
			offset = next.end_of_comment if is_below_heading else next.start
			added = {line, newline}
		}
		if offset == last_offset {
			edit := &edits[len(edits) - 1]
			edit.new_text = strings.concatenate({edit.new_text, added[0], added[1]})
		} else {
			append(&edits, insertion(ctx, file, offset, added))
			last_offset = offset
		}
	}
	return edits[:]
}

@(private = "file")
write_import :: proc(item: New_Import) -> string {
	return strings.concatenate({"import ", item.alias, " " if item.alias != "" else "", "\"", item.path, "\""})
}

@(private = "file")
find_neighbour :: proc(imported: []syntax.Import, path: string) -> (neighbour: syntax.Import, is_before: bool) {
	group, place := group_of_import(path), place_of_import(path)
	first_of_group, last_smaller, last_of_earlier_group := -1, -1, -1
	for candidate, i in imported {
		candidate_group := group_of_import(candidate.path)
		if candidate_group < group {
			last_of_earlier_group = i
		}
		if candidate_group != group {
			continue
		}
		if first_of_group < 0 {
			first_of_group = i
		}
		if candidate_place := place_of_import(candidate.path); candidate_place < place || candidate_place == place && candidate.path < path {
			last_smaller = i
		}
	}
	switch {
	case last_smaller >= 0:
		return imported[last_smaller], false
	case first_of_group >= 0:
		return imported[first_of_group], true
	case last_of_earlier_group >= 0:
		return imported[last_of_earlier_group], false
	}
	return imported[0], true
}

@(private = "file")
add_first_imports :: proc(ctx: ^Context, file: ^syntax.File, sorted: []New_Import, newline: string) -> []lsp.Text_Edit {
	clause := syntax.tree(file).pkg_decl
	if clause == nil || clause.name == "" {
		return nil
	}
	block := strings.builder_make()
	for item, i in sorted {
		if i > 0 {
			strings.write_string(&block, newline)
			if group_of_import(item.path) != group_of_import(sorted[i - 1].path) {
				strings.write_string(&block, newline)
			}
		}
		strings.write_string(&block, write_import(item))
	}
	edits := make([]lsp.Text_Edit, 1)
	edits[0] = insert_below_clause(ctx, file, clause.end.offset, strings.to_string(block), newline)
	return edits
}

@(private = "file")
insert_below_clause :: proc(ctx: ^Context, file: ^syntax.File, end_of_clause: int, block, newline: string) -> lsp.Text_Edit {
	number := text.line_at(file.lines, end_of_clause)
	_, end := text.line_span(file.text, file.lines, number)
	if !syntax.is_only_comment(strings.trim_prefix(strings.trim_space(file.text[end_of_clause:end]), ";")) {
		return insertion(ctx, file, end_of_clause, {newline, newline, block})
	}
	if strings.trim_space(file.text[end:]) == "" {
		return insertion(ctx, file, end, {newline, newline, block})
	}
	next_start, next_end := text.line_span(file.text, file.lines, number + 1)
	if strings.trim_space(file.text[next_start:next_end]) == "" {
		return insertion(ctx, file, int(file.lines[number + 2]), {block, newline, newline})
	}
	return insertion(ctx, file, next_start, {newline, block, newline, newline})
}

@(private = "file")
insertion :: proc(ctx: ^Context, file: ^syntax.File, offset: int, parts: []string) -> lsp.Text_Edit {
	return {range_of(ctx, file, offset, offset), strings.concatenate(parts)}
}
