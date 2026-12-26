package syntax

import "../text"
import "core:odin/ast"
import "core:strings"

Import :: struct {
	declaration:    ^ast.Import_Decl,
	path:           string,
	alias:          string,
	start, end:     int,
	end_of_comment: int,
	end_of_path:    int,
	run:            int,
	starts_line:    bool,
	ends_line:      bool,
	is_movable:     bool,
	begins_block:   bool,
	has_heading:    bool,
}

list_imports :: proc(file: ^File, allocator := context.allocator) -> []Import {
	syntax_tree := tree(file)
	imports := make([dynamic]Import, 0, len(syntax_tree.imports), allocator)
	run := -1
	is_after_import := false
	for statement in syntax_tree.decls {
		declaration, is_import := statement.derived.(^ast.Import_Decl)
		if !is_import {
			is_after_import = false
			continue
		}
		found := read_import(file, declaration)
		found.begins_block = true
		is_same_run := false
		if is_after_import {
			previous := &imports[len(imports) - 1]
			gap := file.text[min(previous.end, found.start):found.start]
			is_same_run = strings.trim_space(gap) == "" && previous.end <= found.start
			found.begins_block = !is_same_run || strings.count(gap, "\n") > 1
			if follows_directly(found) && previous.begins_block && has_comment(previous^) {
				previous.has_heading = true
			}
		}
		if !is_same_run {
			run += 1
		}
		found.run = run
		append(&imports, found)
		is_after_import = true
	}
	split_at_headings(imports[:])
	return imports[:]
}

has_comment :: proc(imported: Import) -> bool {
	return imported.start < imported.end_of_comment
}

follows_directly :: proc(imported: Import) -> bool {
	return !imported.begins_block && !has_comment(imported)
}

@(private = "file")
split_at_headings :: proc(imports: []Import) {
	added := 0
	is_below_heading := false
	for &imported in imports {
		if imported.has_heading || imported.begins_block && is_below_heading {
			added += 1
		}
		if imported.begins_block {
			is_below_heading = imported.has_heading
		}
		imported.run += added
	}
}

@(private = "file")
read_import :: proc(file: ^File, declaration: ^ast.Import_Decl) -> (found: Import) {
	code := file.text
	found.declaration = declaration
	found.alias = declaration.name.text
	quoted, is_quoted := quoted_text(declaration.relpath.text, declaration.relpath.pos.offset)
	found.path = quoted.value

	start := min(first_offset(declaration), len(code))
	line := text.line_at(file.lines, start)
	found.start = int(file.lines[line])
	found.end_of_comment = found.start
	found.starts_line = strings.trim_space(code[found.start:start]) == ""
	if found.starts_line && line > 0 {
		found.start = start_of_docs(file, line, found.start)
	}

	end := min(declaration.relpath.pos.offset + len(declaration.relpath.text), len(code))
	_, end_of_line := text.line_span(code, file.lines, text.line_at(file.lines, end))
	found.end = max(end, end_of_line)
	found.end_of_path = end
	rest := strings.trim_prefix(strings.trim_space(code[end:found.end]), ";")
	found.ends_line = is_only_comment(rest)
	found.is_movable = is_quoted && found.starts_line && found.ends_line
	return
}

is_only_comment :: proc(text_after: string) -> bool {
	code := strings.trim_space(text_after)
	if code == "" || strings.has_prefix(code, "//") {
		return true
	}
	depth := 0
	for i := 0; i + 1 < len(code); {
		switch code[i:i + 2] {
		case "/*":
			depth += 1
			i += 2
		case "*/":
			depth -= 1
			i += 2
		case:
			i += 1
		}
		if depth <= 0 {
			return depth == 0 && i > 1 && is_only_comment(code[i:])
		}
	}
	return false
}

@(private = "file")
start_of_docs :: proc(file: ^File, line, otherwise: int) -> int {
	for comment in tree(file).comments {
		if comment.pos.offset >= otherwise {
			break
		}
		first, last := text.line_at(file.lines, comment.pos.offset), text.line_at(file.lines, comment.end.offset)
		is_above := last == line - 1 && strings.trim_space(file.text[comment.end.offset:otherwise]) == ""
		line_start := int(file.lines[first])
		if is_above && strings.trim_space(file.text[line_start:comment.pos.offset]) == "" {
			return otherwise if has_disabled_import(file.text[line_start:otherwise]) else line_start
		}
	}
	return otherwise
}

@(private = "file")
has_disabled_import :: proc(comment: string) -> bool {
	rest := comment
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(strings.trim_left(line, "/* \t"), "import ") && strings.contains_rune(line, '"') {
			return true
		}
	}
	return false
}

newline_of :: proc(file: ^File) -> string {
	first := strings.index_byte(file.text, '\n')
	return "\r\n" if first > 0 && file.text[first - 1] == '\r' else "\n"
}

written_imports :: proc(file: ^File, allocator := context.allocator) -> []string {
	paths := make([dynamic]string, allocator)
	rest := file.text
	for line in strings.split_lines_iterator(&rest) {
		words := strings.trim_space(line)
		words = strings.trim_left_space(strings.trim_prefix(words, "@require"))
		words = strings.trim_left_space(strings.trim_prefix(words, "foreign"))
		if !strings.has_prefix(words, "import") {
			continue
		}
		_, _, quoted := strings.partition(words, "\"")
		if path, quote, _ := strings.partition(quoted, "\""); quote != "" {
			append(&paths, path)
		}
	}
	return paths[:]
}
