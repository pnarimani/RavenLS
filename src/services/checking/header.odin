package checking

import "../../workspace"
import "core:odin/ast"
import "core:odin/parser"
import "core:odin/tokenizer"
import "core:strings"

Header :: struct {
	package_name:  string,
	imports:       []string,
	declares_main: bool,
	is_included:   bool,
}

read_header :: proc(code: string, target: workspace.Target, allocator := context.allocator) -> (header: Header) {
	imports := make([dynamic]string, allocator)
	tags := make([dynamic]tokenizer.Token, context.temp_allocator)
	comment_depth := 0
	rest := code
	for line in strings.split_lines_iterator(&rest) {
		if comment_depth == 0 {
			statement := strings.trim_left_space(line)
			switch {
			case strings.has_prefix(statement, "import"):
				add_imports(&imports, statement)
			case header.package_name == "" && strings.has_prefix(statement, "#+"):
				append(&tags, tokenizer.Token{kind = .File_Tag, text = statement})
			case header.package_name == "" && has_word(statement, "package"):
				header.package_name = first_word(strings.trim_left_space(statement[len("package"):]))
			case has_word(line, "main"):
				header.declares_main ||= strings.has_prefix(strings.trim_left_space(line[len("main"):]), "::")
			}
		}
		comment_depth = comment_depth_after(line, comment_depth)
	}
	header.imports = imports[:]
	header.is_included = strings.trim_space(code) != "" && matches_target(tags, target)
	return
}

@(private = "file")
matches_target :: proc(tags: [dynamic]tokenizer.Token, target: workspace.Target) -> bool {
	if len(tags) == 0 {
		return true
	}
	parsed := parser.parse_file_tags(ast.File{tags = tags}, context.temp_allocator)
	return parser.match_build_tags(parsed, {os = target.os, arch = target.arch})
}

@(private = "file")
add_imports :: proc(imports: ^[dynamic]string, line: string) {
	rest := line
	for statement in strings.split_iterator(&rest, ";") {
		words := strings.trim_left_space(statement)
		if !has_word(words, "import") {
			return
		}
		quote := strings.index_any(words, "\"`")
		if quote < 0 {
			return
		}
		path := words[quote + 1:]
		end := strings.index_byte(path, words[quote])
		if end < 0 {
			return
		}
		append(imports, path[:end])
	}
}

@(private = "file")
has_word :: proc(line, word: string) -> bool {
	return first_word(line) == word
}

@(private = "file")
first_word :: proc(line: string) -> string {
	return line[:word_length(line)]
}

@(private = "file")
comment_depth_after :: proc(line: string, depth: int) -> int {
	depth := depth
	if depth == 0 && !strings.contains(line, "/*") {
		return 0
	}
	for i := 0; i < len(line); i += 1 {
		pair := line[i:min(i + 2, len(line))]
		switch {
		case pair == "/*":
			depth += 1
			i += 1
		case depth > 0 && pair == "*/":
			depth -= 1
			i += 1
		case depth > 0:
		case pair == "//":
			return 0
		case line[i] == '"' || line[i] == '`' || line[i] == '\'':
			i += quoted_length(line[i:]) - 1
		}
	}
	return depth
}
