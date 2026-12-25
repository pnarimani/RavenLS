package workspace

import "../format"
import "core:encoding/json"
import "core:fmt"

@(private)
Format_Config :: struct {
	indentation:                    json.Value,
	tab_width:                      json.Value,
	max_blank_lines:                json.Value,
	blank_lines_after_control_flow: json.Value,
	line_width:                     json.Value,
	sort_imports:                   bool,
	alignment:                      json.Value,
	braces:                         json.Value,
	semicolons:                     json.Value,
	trailing_commas:                json.Value,
}

@(private)
read_style :: proc(config: Format_Config, problems: ^[dynamic]string) -> format.Style {
	style := format.DEFAULT_STYLE
	read_choice(&style.indents_with_spaces, "indentation", config.indentation, {"tabs", "spaces"}, problems)
	read_number(&style.tab_width, "tab_width", config.tab_width, 1, 16, problems)
	read_number(&style.max_blank_lines, "max_blank_lines", config.max_blank_lines, 0, 100, problems)
	read_number(&style.blank_lines_after_control_flow, "blank_lines_after_control_flow", config.blank_lines_after_control_flow, 0, 100, problems)
	if number, is_number := whole_number(config.line_width); !is_number || number != 0 {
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
read_choice :: proc(setting: ^$T, name: string, value: json.Value, choices: []string, problems: ^[dynamic]string) {
	if is_unset(value) {
		return
	}
	text, _ := value.(json.String)
	for choice, i in choices {
		if text == choice {
			setting^ = T(i)
			return
		}
	}
	append(problems, fmt.aprintf("%s: format setting %q must be one of %v", CONFIG_NAME, name, choices))
}

@(private = "file")
read_number :: proc(setting: ^int, name: string, value: json.Value, least, most: int, problems: ^[dynamic]string) {
	if is_unset(value) {
		return
	}
	number, is_number := whole_number(value)
	if !is_number || number < least || number > most {
		append(problems, fmt.aprintf("%s: format setting %q must be between %d and %d", CONFIG_NAME, name, least, most))
		return
	}
	setting^ = number
}

@(private = "file")
is_unset :: proc(value: json.Value) -> bool {
	_, is_null := value.(json.Null)
	return value == nil || is_null
}

@(private = "file")
whole_number :: proc(value: json.Value) -> (number: int, ok: bool) {
	#partial switch content in value {
	case json.Integer:
		return int(content), true
	case json.Float:
		return int(content), content == json.Float(int(content))
	}
	return
}
