package testkit

import "core:fmt"
import "core:strings"

DEFAULT_PATH :: "main.odin"
FILE_HEADER :: "=== "

Project_File :: struct {
	path:   string,
	source: Marked_Source,
}

@(private)
Section :: struct {
	path: string,
	body: string,
}

@(private)
split_sections :: proc(source: string) -> []Section {
	body := strings.trim_prefix(source, "\n")
	sections := make([dynamic]Section)
	path := DEFAULT_PATH
	start := 0
	for offset := 0; offset < len(body); {
		line_end := strings.index_byte(body[offset:], '\n')
		next := len(body) if line_end < 0 else offset + line_end + 1
		if strings.has_prefix(body[offset:next], FILE_HEADER) {
			if offset > start || path != DEFAULT_PATH {
				append(&sections, Section{path, body[start:offset]})
			}
			path = strings.trim_space(body[offset + len(FILE_HEADER):next])
			start = next
		}
		offset = next
	}
	append(&sections, Section{path, body[start:]})
	return sections[:]
}

parse_project :: proc(source: string, labels := KNOWN_LABELS) -> (files: []Project_File, problem: string) {
	sections := split_sections(source)
	files = make([]Project_File, len(sections))
	for section, i in sections {
		files[i].path = section.path
		files[i].source, problem = parse_markers(section.body, labels)
		if problem != "" {
			return nil, fmt.aprintf("%s: %s", section.path, problem)
		}
	}
	return files, ""
}

find_file :: proc(files: []Project_File, path: string) -> (file: ^Project_File, found: bool) {
	for &candidate in files {
		if candidate.path == path {
			return &candidate, true
		}
	}
	return nil, false
}

join_source :: proc(parts: ..string) -> string {
	return strings.concatenate(parts, context.temp_allocator)
}
