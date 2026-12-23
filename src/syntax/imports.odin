package syntax

import "../text"
import "core:odin/ast"
import "core:strings"

Import :: struct {
	declaration: ^ast.Import_Decl,
	path:        string,
	alias:       string,
	start, end:  int,
	run:         int,
	is_movable:  bool,
}

list_imports :: proc(file: ^File, allocator := context.allocator) -> []Import {
	syntax_tree := tree(file)
	imports := make([dynamic]Import, 0, len(syntax_tree.imports), allocator)
	run := -1
	is_run_open := false
	for statement in syntax_tree.decls {
		declaration, is_import := statement.derived.(^ast.Import_Decl)
		if !is_import {
			is_run_open = false
			continue
		}
		found := read_import(file, declaration)
		if is_run_open {
			previous := imports[len(imports) - 1]
			gap := file.text[min(previous.end, found.start):found.start]
			is_run_open = strings.trim_space(gap) == "" && previous.end <= found.start
		}
		if !is_run_open {
			run += 1
			is_run_open = true
		}
		found.run = run
		append(&imports, found)
	}
	return imports[:]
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
	is_first_in_line := strings.trim_space(code[found.start:start]) == ""
	if is_first_in_line && line > 0 {
		found.start = start_of_docs(file, line, found.start)
	}

	end := min(declaration.relpath.pos.offset + len(declaration.relpath.text), len(code))
	_, end_of_line := text.line_span(code, file.lines, text.line_at(file.lines, end))
	found.end = max(end, end_of_line)
	rest := strings.trim_space(code[end:found.end])
	rest = strings.trim_space(strings.trim_prefix(rest, ";"))
	is_last_in_line := rest == "" || strings.has_prefix(rest, "//") || strings.has_prefix(rest, "/*") && strings.index(rest, "*/") == len(rest) - 2
	found.is_movable = is_quoted && is_first_in_line && is_last_in_line && !declaration.is_using
	return
}

@(private = "file")
start_of_docs :: proc(file: ^File, line, otherwise: int) -> int {
	for comment in tree(file).comments {
		if comment.pos.offset >= otherwise {
			break
		}
		first, last := text.line_at(file.lines, comment.pos.offset), text.line_at(file.lines, comment.end.offset)
		line_start := int(file.lines[first])
		if last == line - 1 && strings.trim_space(file.text[line_start:comment.pos.offset]) == "" {
			return line_start
		}
	}
	return otherwise
}

newline_of :: proc(file: ^File) -> string {
	first := strings.index_byte(file.text, '\n')
	return "\r\n" if first > 0 && file.text[first - 1] == '\r' else "\n"
}
