package format

Style :: struct {
	indents_with_spaces: bool,
	tab_width:           int,
	max_blank_lines:     int,
	keeps_braces:        bool,
	keeps_semicolons:    bool,
	keeps_last_commas:   bool,
}

DEFAULT_STYLE :: Style {
	tab_width       = 4,
	max_blank_lines = 2,
}
