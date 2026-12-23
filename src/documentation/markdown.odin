package documentation

import "../lsp"
import "core:strings"

@(private = "file")
MAX_TITLE_WORDS :: 5

preferred_markup :: proc(formats: []string) -> string {
	for format in formats {
		if format == lsp.MARKDOWN || format == lsp.PLAIN_TEXT {
			return format
		}
	}
	return lsp.PLAIN_TEXT
}

render :: proc(text, markup: string, allocator := context.allocator) -> string {
	return markdown_of(text, allocator) if markup == lsp.MARKDOWN else strings.clone(text, allocator)
}

@(private = "file")
markdown_of :: proc(text: string, allocator := context.allocator) -> string {
	lines := strings.split_lines(text, context.temp_allocator)
	b := strings.builder_make(allocator)
	title := ""
	is_fenced, is_in_list := false, false
	for i := 0; i < len(lines); i += 1 {
		line := lines[i]
		if strings.has_prefix(strings.trim_left_space(line), "```") {
			is_fenced = !is_fenced
			write_line(&b, line)
			continue
		}
		if is_fenced {
			write_line(&b, line)
			continue
		}
		if line == "" {
			if i + 1 < len(lines) && title != "" && is_indented(lines[i + 1]) {
				continue
			}
			write_line(&b, line)
			continue
		}
		if is_indented(line) && !is_in_list {
			i = write_code(&b, lines, i, title)
			title = ""
			continue
		}
		is_in_list = is_list_item(line) || is_in_list && is_indented(line)
		title = ""
		if is_title(lines, i) {
			title = strings.trim_suffix(line, ":")
			write_line(&b, strings.concatenate({"**", title, "**"}, context.temp_allocator))
			continue
		}
		write_prose(&b, line)
		write_line(&b, "")
	}
	return strings.trim_right_space(strings.to_string(b))
}

@(private = "file")
write_line :: proc(b: ^strings.Builder, line: string) {
	strings.write_string(b, line)
	strings.write_byte(b, '\n')
}

@(private = "file")
is_indented :: proc(line: string) -> bool {
	return strings.has_prefix(line, "\t") || strings.has_prefix(line, "    ")
}

@(private = "file")
is_list_item :: proc(line: string) -> bool {
	trimmed := strings.trim_left(line, " \t")
	if strings.has_prefix(trimmed, "- ") || strings.has_prefix(trimmed, "* ") {
		return true
	}
	after_number := strings.trim_left(trimmed, "0123456789")
	return len(after_number) < len(trimmed) && (strings.has_prefix(after_number, ". ") || strings.has_prefix(after_number, ") "))
}

@(private = "file")
is_title :: proc(lines: []string, index: int) -> bool {
	line := lines[index]
	if !strings.has_suffix(line, ":") || line[0] < 'A' || line[0] > 'Z' || strings.count(line, " ") >= MAX_TITLE_WORDS || strings.contains(line, "`") {
		return false
	}
	if index > 0 && lines[index - 1] != "" && !is_indented(lines[index - 1]) {
		return false
	}
	next := index + 1
	for next < len(lines) && lines[next] == "" {
		next += 1
	}
	return next < len(lines) && (is_indented(lines[next]) || is_list_item(lines[next]))
}

@(private = "file")
write_code :: proc(b: ^strings.Builder, lines: []string, first: int, title: string) -> (last: int) {
	last = first
	for i := first; i < len(lines) && (lines[i] == "" || is_indented(lines[i])); i += 1 {
		if lines[i] != "" {
			last = i
		}
	}
	block := make([]string, last - first + 1, context.temp_allocator)
	copy(block, lines[first:last + 1])
	remove_common_indentation(block)
	write_line(b, "```odin" if is_odin(block, title) else "```text")
	for line in block {
		write_line(b, line)
	}
	write_line(b, "```")
	return
}

@(private = "file")
is_odin :: proc(block: []string, title: string) -> bool {
	if strings.has_prefix(title, "Example") {
		return true
	}
	if strings.has_prefix(title, "Output") {
		return false
	}
	for line in block {
		if strings.contains(line, " :: ") || strings.contains(line, " := ") || strings.has_prefix(line, "import \"") {
			return true
		}
	}
	return false
}

@(private = "file")
write_prose :: proc(b: ^strings.Builder, line: string) {
	is_code := false
	for i := 0; i < len(line); i += 1 {
		switch {
		case line[i] == '`':
			is_code = !is_code
			strings.write_byte(b, '`')
		case line[i] == '<' && !is_code:
			strings.write_string(b, `\<`)
		case strings.has_prefix(line[i:], "[[") && !is_code:
			length := write_link(b, line[i:])
			if length == 0 {
				strings.write_byte(b, '[')
			} else {
				i += length - 1
			}
		case:
			strings.write_byte(b, line[i])
		}
	}
}

@(private = "file")
write_link :: proc(b: ^strings.Builder, line: string) -> (length: int) {
	end := strings.index(line, "]]")
	if end < 0 {
		return
	}
	inner := line[2:end]
	name, _, url := strings.partition(inner, ";")
	name, url = strings.trim_space(name), strings.trim_space(url)
	if url == "" {
		name, url = "", name
	}
	if !strings.has_prefix(url, "http") {
		return
	}
	if name == "" {
		strings.write_string(b, "<")
		strings.write_string(b, url)
		strings.write_string(b, ">")
	} else {
		strings.write_string(b, "[")
		strings.write_string(b, name)
		strings.write_string(b, "](")
		strings.write_string(b, url)
		strings.write_string(b, ")")
	}
	return end + 2
}
