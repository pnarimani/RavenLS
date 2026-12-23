package documentation

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

comment_of :: proc(symbol: ^sema.Symbol, allocator := context.allocator) -> string {
	if symbol.file == nil || symbol.node == nil {
		return ""
	}
	above, after := comments_around(symbol.file, symbol.node)
	return joined_texts(text_of_comments(above, context.temp_allocator), text_of_comments(after, context.temp_allocator), allocator)
}

comment_of_package :: proc(session: ^sema.Session, package_: ^sema.Package, allocator := context.allocator) -> string {
	files := sema.files_in_package(session, package_, context.temp_allocator)
	for wants_doc_file in ([]bool{true, false}) {
		for file in files {
			docs := syntax.tree(file).docs
			if docs == nil || wants_doc_file && !strings.has_suffix(file.path, "/doc.odin") {
				continue
			}
			if text := text_of_comments(texts_of(docs.list), context.temp_allocator); text != "" {
				return strings.clone(text, allocator)
			}
		}
	}
	return ""
}

text_of_comments :: proc(comments: []string, allocator := context.allocator) -> string {
	lines := make([dynamic]string, context.temp_allocator)
	first_of_run := 0
	is_in_run := false
	for comment in comments {
		if strings.has_prefix(comment, "//") {
			if !is_in_run {
				first_of_run = len(lines)
			}
			is_in_run = true
			append(&lines, strings.trim_right_space(strings.trim_left(comment, "/!")))
			continue
		}
		if is_in_run {
			remove_common_indentation(lines[first_of_run:])
			is_in_run = false
		}
		append_block(&lines, comment)
	}
	if is_in_run {
		remove_common_indentation(lines[first_of_run:])
	}
	kept := 0
	for line in lines {
		if !is_ornament(line) {
			lines[kept] = line
			kept += 1
		}
	}
	joined := strings.join(lines[:kept], "\n", context.temp_allocator)
	return strings.clone(strings.trim_right_space(strings.trim_left(joined, "\n")), allocator)
}

@(private = "file")
append_block :: proc(lines: ^[dynamic]string, comment: string) {
	inner := strings.trim_suffix(strings.trim_prefix(comment, "/*"), "*/")
	inner = strings.trim_left(inner, "*!")
	first := len(lines)
	for line in strings.split_iterator(&inner, "\n") {
		append(lines, strings.trim_right_space(line))
	}
	if len(lines) == first {
		return
	}
	lines[first] = strings.trim_left_space(lines[first])
	rest := lines[first + 1:]
	if has_column_of_stars(rest) {
		for &line in rest {
			line = strings.trim_prefix(strings.trim_left_space(line), "*")
		}
	}
	remove_common_indentation(rest)
}

@(private = "file")
has_column_of_stars :: proc(lines: []string) -> bool {
	stars := 0
	for line in lines {
		trimmed := strings.trim_left_space(line)
		if trimmed != "" && trimmed[0] != '*' || strings.has_prefix(trimmed, "**") {
			return false
		}
		stars += int(trimmed != "")
	}
	return stars > 0
}

@(private)
remove_common_indentation :: proc(lines: []string) {
	common := ""
	is_first := true
	for line in lines {
		if line == "" {
			continue
		}
		indentation := line[:len(line) - len(strings.trim_left_space(line))]
		common = indentation if is_first else common[:strings.prefix_length(common, indentation)]
		is_first = false
	}
	for &line in lines {
		line = strings.trim_prefix(line, common)
	}
}

@(private = "file")
is_ornament :: proc(line: string) -> bool {
	return len(line) >= 3 && strings.trim(line, "/*-=~# ") == ""
}

@(private)
joined_texts :: proc(first, second: string, allocator := context.allocator) -> string {
	if first == "" || second == "" {
		return strings.clone(first if second == "" else second, allocator)
	}
	return strings.concatenate({first, "\n\n", second}, allocator)
}

@(private = "file")
comments_around :: proc(file: ^syntax.File, node: ^ast.Node) -> (above, after: []string) {
	start, end := syntax.extent_of(node)
	groups := syntax.tree(file).comments[:]
	next := first_group_from(groups, start)
	if next > 0 && begins_its_line(file.text, start) {
		above = comments_ending_above(file.text, groups[next - 1].list, start)
	}
	if strings.contains_rune(file.text[start:end], '\n') {
		return
	}
	for next < len(groups) && groups[next].pos.offset < end {
		next += 1
	}
	if next < len(groups) && strings.trim(file.text[end:groups[next].pos.offset], ",; \t") == "" {
		after = texts_of(groups[next].list[:1])
	}
	return
}

@(private)
first_group_from :: proc(groups: []^ast.Comment_Group, offset: int) -> int {
	low, high := 0, len(groups)
	for low < high {
		middle := (low + high) / 2
		if groups[middle].pos.offset < offset {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low
}

@(private = "file")
begins_its_line :: proc(text: string, offset: int) -> bool {
	line_start := strings.last_index_byte(text[:offset], '\n') + 1
	return strings.index_any(text[line_start:offset], ",;({") < 0
}

@(private = "file")
comments_ending_above :: proc(text: string, comments: []tokenizer.Token, offset: int) -> []string {
	first := len(comments)
	next_line := strings.last_index_byte(text[:offset], '\n') + 1
	#reverse for comment, i in comments {
		end := comment.pos.offset + len(comment.text)
		line_start := strings.last_index_byte(text[:comment.pos.offset], '\n') + 1
		if end >= next_line || strings.trim_space(text[end:next_line - 1]) != "" || strings.contains_rune(text[end:next_line - 1], '\n') {
			break
		}
		if strings.trim_space(text[line_start:comment.pos.offset]) != "" {
			break
		}
		first = i
		next_line = line_start
	}
	return texts_of(comments[first:])
}

@(private)
texts_of :: proc(comments: []tokenizer.Token) -> []string {
	texts := make([]string, len(comments), context.temp_allocator)
	for comment, i in comments {
		texts[i] = comment.text
	}
	return texts
}
