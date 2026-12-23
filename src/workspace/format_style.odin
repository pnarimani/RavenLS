package workspace

import "../format"
import "core:fmt"

@(private)
Format_Config :: struct {
	indentation:     string,
	tab_width:       Maybe(int),
	max_blank_lines: Maybe(int),
	line_width:      Maybe(int),
	sort_imports:    bool,
	alignment:       string,
	braces:          string,
	semicolons:      string,
	trailing_commas: string,
}

@(private)
read_style :: proc(config: Format_Config, problems: ^[dynamic]string) -> format.Style {
	style := format.DEFAULT_STYLE
	read_choice(&style.indents_with_spaces, "indentation", config.indentation, {"tabs", "spaces"}, problems)
	read_number(&style.tab_width, "tab_width", config.tab_width, 1, 16, problems)
	read_number(&style.max_blank_lines, "max_blank_lines", config.max_blank_lines, 0, 100, problems)
	if config.line_width != 0 {
		read_number(&style.line_width, "line_width", config.line_width, 20, 1000, problems)
	}
	style.sorts_imports = config.sort_imports
	read_choice(&style.alignment, "alignment", config.alignment, {"keep", "always", "never"}, problems)
	read_choice(&style.keeps_braces, "braces", config.braces, {"attached", "keep"}, problems)
	read_choice(&style.keeps_semicolons, "semicolons", config.semicolons, {"remove", "keep"}, problems)
	read_choice(&style.keeps_last_commas, "trailing_commas", config.trailing_commas, {"add", "keep"}, problems)
	return style
}

@(private = "file")
read_choice :: proc(setting: ^$T, name, value: string, choices: []string, problems: ^[dynamic]string) {
	if value == "" {
		return
	}
	for choice, i in choices {
		if value == choice {
			setting^ = T(i)
			return
		}
	}
	append(problems, fmt.aprintf("%s: format setting %q must be one of %v", CONFIG_NAME, name, choices))
}

@(private = "file")
read_number :: proc(setting: ^int, name: string, value: Maybe(int), least, most: int, problems: ^[dynamic]string) {
	number, is_set := value.?
	if !is_set {
		return
	}
	if number < least || number > most {
		append(problems, fmt.aprintf("%s: format setting %q must be between %d and %d", CONFIG_NAME, name, least, most))
		return
	}
	setting^ = number
}
