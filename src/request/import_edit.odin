package request

import "../lsp"
import "../syntax"
import "../text"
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

add_import :: proc(ctx: ^Context, file: ^syntax.File, path: string, alias := "") -> (edit: lsp.Text_Edit, ok: bool) {
	newline := syntax.newline_of(file)
	line := strings.concatenate({"import ", alias, " " if alias != "" else "", "\"", path, "\""})
	imported := make([dynamic]syntax.Import, context.temp_allocator)
	for candidate in syntax.list_imports(file, context.temp_allocator) {
		if candidate.path != "" {
			append(&imported, candidate)
		}
	}
	if len(imported) == 0 {
		return add_first_import(ctx, file, line, newline)
	}
	next, is_before := find_neighbour(imported[:], path)
	if is_before && next.starts_line {
		return insertion(ctx, file, next.start, {line, newline}), true
	}
	end := next.end if next.ends_line else next.end_of_path
	return insertion(ctx, file, end, {newline, line}), true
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
add_first_import :: proc(ctx: ^Context, file: ^syntax.File, line, newline: string) -> (edit: lsp.Text_Edit, ok: bool) {
	clause := syntax.tree(file).pkg_decl
	if clause == nil || clause.name == "" {
		return
	}
	number := text.line_at(file.lines, clause.end.offset)
	_, end := text.line_span(file.text, file.lines, number)
	if !syntax.is_only_comment(strings.trim_prefix(strings.trim_space(file.text[clause.end.offset:end]), ";")) {
		return insertion(ctx, file, clause.end.offset, {newline, newline, line}), true
	}
	if strings.trim_space(file.text[end:]) == "" {
		return insertion(ctx, file, end, {newline, newline, line}), true
	}
	next_start, next_end := text.line_span(file.text, file.lines, number + 1)
	if strings.trim_space(file.text[next_start:next_end]) == "" {
		return insertion(ctx, file, int(file.lines[number + 2]), {line, newline, newline}), true
	}
	return insertion(ctx, file, next_start, {newline, line, newline, newline}), true
}

@(private = "file")
insertion :: proc(ctx: ^Context, file: ^syntax.File, offset: int, parts: []string) -> lsp.Text_Edit {
	return {range_of(ctx, file, offset, offset), strings.concatenate(parts)}
}
