package folding

import "core:strings"

@(private)
Kind :: enum {
	Bracket,
	Body,
	Comment,
	Imports,
}

@(private)
Fold :: struct {
	start, end: int,
	kind:       Kind,
}

@(private)
Case_State :: enum {
	None,
	Head,
	Body,
}

@(private)
Open_Bracket :: struct {
	offset:     int,
	indent:     int,
	closer:     byte,
	case_state: Case_State,
	case_start: int,
}

@(private)
Run :: struct {
	start, end: int,
	count:      int,
}

@(private)
Scanner :: struct {
	code:             string,
	folds:            [dynamic]Fold,
	open:             [dynamic]Open_Bracket,
	line_start:       int,
	indent:           int,
	is_line_empty:    bool,
	comments:         Run,
	imports:          Run,
	is_import:        bool,
	is_after_foreign: bool,
}

@(private)
find_folds :: proc(code: string) -> []Fold {
	scanner := Scanner {
		code          = code,
		folds         = make([dynamic]Fold, 0, 1024),
		open          = make([dynamic]Open_Bracket, 0, 64),
		is_line_empty = true,
	}
	for offset := 0; offset < len(code); {
		character := code[offset]
		switch character {
		case '\n':
			end_line(&scanner, offset)
			offset += 1
			continue
		case ' ', '\t', '\r':
			offset += 1
			continue
		case '/':
			if strings.has_prefix(code[offset:], "//") {
				offset = scan_line_comment(&scanner, offset)
				scanner.is_line_empty = false
				continue
			}
			if strings.has_prefix(code[offset:], "/*") {
				offset = scan_block_comment(&scanner, offset)
				scanner.is_line_empty = false
				continue
			}
		}
		if scanner.is_line_empty {
			scanner.indent = offset - scanner.line_start
			finish_comments(&scanner)
		}
		offset = scan_token(&scanner, offset)
		scanner.is_line_empty = false
	}
	finish_comments(&scanner)
	finish_imports(&scanner)
	return scanner.folds[:]
}

@(private)
scan_token :: proc(scanner: ^Scanner, offset: int) -> (next: int) {
	code := scanner.code
	character := code[offset]
	switch character {
	case '"', '\'':
		return end_of_quoted(code, offset)
	case '`':
		return scan_raw_string(scanner, offset)
	case '(', '[', '{':
		if len(scanner.open) == 0 && character == '{' && scanner.is_line_empty {
			finish_imports(scanner)
		}
		append(&scanner.open, Open_Bracket{offset = offset, indent = scanner.indent, closer = closer_of(character)})
	case ')', ']', '}':
		close_bracket(scanner, offset)
	case ':':
		if len(scanner.open) > 0 {
			bracket := &scanner.open[len(scanner.open) - 1]
			if bracket.case_state == .Head {
				bracket.case_state = .Body
				bracket.case_start = offset + 1
			}
		}
	case 'a' ..= 'z', 'A' ..= 'Z', '_', 0x80 ..= 0xff:
		return scan_word(scanner, offset)
	case '0' ..= '9':
		return end_of_word(code, offset)
	}
	return offset + 1
}

@(private)
scan_word :: proc(scanner: ^Scanner, offset: int) -> (next: int) {
	next = end_of_word(scanner.code, offset)
	word := scanner.code[offset:next]
	if len(scanner.open) > 0 {
		bracket := &scanner.open[len(scanner.open) - 1]
		if word == "case" && bracket.closer == '}' {
			finish_case(scanner, bracket, offset)
			bracket.case_state = .Head
		}
		return
	}
	switch {
	case word == "import":
		if scanner.imports.count == 0 && !scanner.is_after_foreign {
			scanner.imports.start = offset
		}
		scanner.imports.count += 1
		scanner.is_import = true
	case word == "foreign" && scanner.is_line_empty:
		scanner.is_after_foreign = true
		if scanner.imports.count == 0 {
			scanner.imports.start = offset
		}
		return
	case !scanner.is_import:
		finish_imports(scanner)
	}
	scanner.is_after_foreign = false
	return
}

@(private)
end_line :: proc(scanner: ^Scanner, offset: int) {
	if len(scanner.open) == 0 && scanner.is_import {
		scanner.imports.end = offset
		scanner.is_import = false
	}
	if scanner.is_line_empty {
		finish_comments(scanner)
	}
	scanner.is_line_empty = true
	scanner.line_start = offset + 1
}

@(private)
scan_line_comment :: proc(scanner: ^Scanner, offset: int) -> (next: int) {
	length := strings.index_byte(scanner.code[offset:], '\n')
	next = len(scanner.code) if length < 0 else offset + length
	if !scanner.is_line_empty {
		finish_comments(scanner)
		return
	}
	if scanner.comments.count == 0 {
		scanner.comments.start = offset
	}
	scanner.comments.count += 1
	scanner.comments.end = next
	return
}

@(private)
scan_block_comment :: proc(scanner: ^Scanner, offset: int) -> (next: int) {
	finish_comments(scanner)
	code := scanner.code
	depth := 1
	next = offset + 2
	for next < len(code) && depth > 0 {
		switch {
		case strings.has_prefix(code[next:], "/*"):
			depth += 1
			next += 1
		case strings.has_prefix(code[next:], "*/"):
			depth -= 1
			next += 1
		case code[next] == '\n':
			scanner.line_start = next + 1
		}
		next += 1
	}
	next = min(next, len(code))
	append(&scanner.folds, Fold{end_of_line(code, offset), next, .Comment})
	return
}

@(private)
scan_raw_string :: proc(scanner: ^Scanner, offset: int) -> (next: int) {
	code := scanner.code
	length := strings.index_byte(code[offset + 1:], '`')
	if length < 0 {
		return len(code)
	}
	last := offset + 1 + length
	append(&scanner.folds, Fold{offset + 1, last, .Bracket})
	if newline := strings.last_index_byte(code[offset:last], '\n'); newline >= 0 {
		scanner.line_start = offset + newline + 1
	}
	return last + 1
}

@(private)
close_bracket :: proc(scanner: ^Scanner, offset: int) {
	closer := scanner.code[offset]
	opener := -1
	#reverse for bracket, i in scanner.open {
		if bracket.closer != closer {
			continue
		}
		if opener < 0 {
			opener = i
		}
		if !scanner.is_line_empty || bracket.indent == scanner.indent {
			opener = i
			break
		}
	}
	if opener < 0 {
		return
	}
	bracket := &scanner.open[opener]
	finish_case(scanner, bracket, offset)
	append(&scanner.folds, Fold{bracket.offset + 1, offset, .Bracket})
	scanner.indent = bracket.indent
	resize(&scanner.open, opener)
}

@(private)
finish_case :: proc(scanner: ^Scanner, bracket: ^Open_Bracket, next: int) {
	if bracket.case_state == .Body {
		body := strings.trim_right_space(scanner.code[bracket.case_start:next])
		append(&scanner.folds, Fold{bracket.case_start, bracket.case_start + len(body), .Body})
	}
	bracket.case_state = .None
}

@(private)
finish_comments :: proc(scanner: ^Scanner) {
	finish_run(scanner, &scanner.comments, .Comment)
}

@(private)
finish_imports :: proc(scanner: ^Scanner) {
	finish_run(scanner, &scanner.imports, .Imports)
}

@(private)
finish_run :: proc(scanner: ^Scanner, run: ^Run, kind: Kind) {
	if run.count > 1 {
		append(&scanner.folds, Fold{end_of_line(scanner.code, run.start), run.end, kind})
	}
	run^ = {}
}

@(private)
end_of_line :: proc(code: string, offset: int) -> int {
	length := strings.index_byte(code[offset:], '\n')
	return len(code) if length < 0 else offset + length
}

@(private)
end_of_word :: proc(code: string, start: int) -> int {
	for offset in start ..< len(code) {
		switch code[offset] {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		case:
			return offset
		}
	}
	return len(code)
}

@(private)
end_of_quoted :: proc(code: string, start: int) -> int {
	for offset := start + 1; offset < len(code); offset += 1 {
		switch code[offset] {
		case code[start]:
			return offset + 1
		case '\n':
			return offset
		case '\\':
			if offset + 1 < len(code) && code[offset + 1] != '\n' {
				offset += 1
			}
		}
	}
	return len(code)
}

@(private)
closer_of :: proc(opener: byte) -> byte {
	switch opener {
	case '(':
		return ')'
	case '[':
		return ']'
	}
	return '}'
}
