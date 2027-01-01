package compiler

import "../workspace"
import "core:odin/tokenizer"
import "core:strings"

Header :: struct {
	package_name:  string,
	imports:       []string,
	declares_main: bool,
	is_included:   bool,
	is_buildable:  bool,
}

read_header :: proc(code: string, target: workspace.Target, allocator := context.allocator, project := "") -> (header: Header) {
	imports := make([dynamic]string, allocator)
	tags := make([dynamic]tokenizer.Token, context.temp_allocator)
	enclosure: Enclosure
	rest := code
	for line in strings.split_lines_iterator(&rest) {
		if enclosure == {} {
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
		enclosure = enclosure_after(line, enclosure)
	}
	header.imports = imports[:]
	header.is_buildable = strings.trim_space(code) != "" && workspace.matches_build_tags(tags[:], target)
	header.is_included = header.is_buildable && workspace.matches_build_tags(tags[:], target, {project})
	return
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
Enclosure :: struct {
	comment_depth: int,
	closing_quote: string,
}

@(private = "file")
may_enclose :: proc(line: string) -> bool {
	for i in 0 ..< len(line) {
		switch line[i] {
		case '`':
			return true
		case '*':
			if i > 0 && line[i - 1] == '/' {
				return true
			}
		case '"':
			if i + 2 < len(line) && line[i + 1] == '"' && line[i + 2] == '"' {
				return true
			}
		}
	}
	return false
}

@(private = "file")
enclosure_after :: proc(line: string, before: Enclosure) -> Enclosure {
	if before == {} && !may_enclose(line) {
		return {}
	}
	enclosure := before
	for i := 0; i < len(line); {
		rest := line[i:]
		switch {
		case enclosure.closing_quote != "":
			if strings.has_prefix(rest, enclosure.closing_quote) {
				i += len(enclosure.closing_quote)
				enclosure.closing_quote = ""
			} else {
				i += 2 if rest[0] == '\\' && enclosure.closing_quote == `"""` else 1
			}
		case strings.has_prefix(rest, "/*"):
			enclosure.comment_depth += 1
			i += 2
		case enclosure.comment_depth > 0:
			is_end := strings.has_prefix(rest, "*/")
			enclosure.comment_depth -= int(is_end)
			i += 2 if is_end else 1
		case strings.has_prefix(rest, "//"):
			return {}
		case strings.has_prefix(rest, `"""`), strings.has_prefix(rest, "```"):
			enclosure.closing_quote = `"""` if rest[0] == '"' else "```"
			i += 3
		case rest[0] == '`':
			enclosure.closing_quote = "`"
			i += 1
		case rest[0] == '"' || rest[0] == '\'':
			i += quoted_length(rest)
		case:
			i += 1
		}
	}
	return enclosure
}
