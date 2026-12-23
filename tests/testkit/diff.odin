package testkit

import "core:diff"
import "core:fmt"
import "core:strings"

Change :: struct {
	before, after: []Project_File,
}

parse_diff :: proc(source: string) -> (change: Change, problem: string) {
	add_side :: proc(files: ^[dynamic]Project_File, path, code: string) -> (problem: string) {
		marked: Marked_Source
		marked, problem = parse_markers(code)
		append(files, Project_File{path, marked})
		return
	}

	before := make([dynamic]Project_File)
	after := make([dynamic]Project_File)
	for section in split_sections(source) {
		old_code := strings.builder_make()
		new_code := strings.builder_make()
		has_old, has_new: bool

		lines := section.body
		for line in strings.split_lines_after_iterator(&lines) {
			switch line[0] {
			case ' ', '\n':
				content := line if line[0] == '\n' else line[1:]
				strings.write_string(&old_code, content)
				strings.write_string(&new_code, content)
				has_old = true
				has_new = true
			case '-':
				strings.write_string(&old_code, line[1:])
				has_old = true
			case '+':
				strings.write_string(&new_code, line[1:])
				has_new = true
			case:
				text := strings.trim_right(line, "\n")
				return {}, fmt.aprintf("diff line %q starts with neither ' ', '-' nor '+'", text)
			}
		}

		if has_old {
			problem = add_side(&before, section.path, strings.to_string(old_code))
		}
		if has_new && problem == "" {
			problem = add_side(&after, section.path, strings.to_string(new_code))
		}
		if problem != "" {
			return {}, fmt.aprintf("%s: %s", section.path, problem)
		}
	}
	return {before[:], after[:]}, ""
}

render_diff :: proc(before, after: []Project_File) -> string {
	paths := make([dynamic]string)
	for file in before {
		append(&paths, file.path)
	}
	for file in after {
		if _, known := find_file(before, file.path); !known {
			append(&paths, file.path)
		}
	}

	output := strings.builder_make()
	show_headers := len(paths) > 1 || len(paths) == 1 && paths[0] != DEFAULT_PATH
	for path in paths {
		if show_headers {
			fmt.sbprintln(&output, FILE_HEADER, path, sep = "")
		}
		old_source, new_source: Marked_Source
		if file, found := find_file(before, path); found {
			old_source = file.source
		}
		if file, found := find_file(after, path); found {
			new_source = file.source
		}
		write_file_diff(&output, old_source, new_source)
	}
	return strings.to_string(output)
}

@(private = "file")
write_file_diff :: proc(output: ^strings.Builder, before, after: Marked_Source) {
	marked_lines := strings.split_lines(render_markers(before))
	if before.text == after.text {
		for line, i in marked_lines {
			if i < len(marked_lines) - 1 || line != "" {
				write_diff_line(output, ' ', line)
			}
		}
		return
	}
	line_count := strings.count(before.text, "\n") + strings.count(after.text, "\n") + 2
	changed, _ := diff.diff_text(before.text, after.text, context.allocator, context.temp_allocator)
	lines := diff.unified_iterator_make(changed, line_count)
	for line in diff.unified_iterate(&lines) {
		switch line.kind {
		case .Equal:
			write_diff_line(output, ' ', marked_lines[line.a_line - 1])
		case .Delete:
			write_diff_line(output, '-', marked_lines[line.a_line - 1])
		case .Insert:
			write_diff_line(output, '+', line.text)
		case .Hunk_Header, .No_Newline:
		}
	}
}

@(private = "file")
write_diff_line :: proc(output: ^strings.Builder, prefix: byte, line: string) {
	if prefix != ' ' || line != "" {
		strings.write_byte(output, prefix)
	}
	strings.write_string(output, line)
	strings.write_byte(output, '\n')
}
