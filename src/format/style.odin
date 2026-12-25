package format

Alignment :: enum u8 {
	Keep,
	Always,
	Never,
}

Style :: struct {
	indents_with_spaces:            bool,
	tab_width:                      int,
	max_blank_lines:                int,
	blank_lines_after_control_flow: int,
	line_width:                     int,
	sorts_imports:                  bool,
	alignment:                      Alignment,
	keeps_braces:                   bool,
	keeps_semicolons:               bool,
	keeps_last_commas:              bool,
	keeps_last_line:                bool,
}

DEFAULT_STYLE :: Style {
	tab_width       = 4,
	max_blank_lines = 2,
}
