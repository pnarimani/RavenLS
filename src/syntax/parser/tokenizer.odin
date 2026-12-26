package parser

import "core:odin/tokenizer"
import "core:sync"
import "core:unicode"
import "core:unicode/utf8"

Pos :: tokenizer.Pos
Token :: tokenizer.Token
Token_Kind :: tokenizer.Token_Kind

Tokenizer_Flag :: enum {
	Insert_Semicolon,
}
Tokenizer_Flags :: distinct bit_set[Tokenizer_Flag; u32]

Tokenizer :: struct {
	path: string,
	src:  string,
	err:  Error_Handler,

	flags: Tokenizer_Flags,

	ch:          rune,
	offset:      int,
	read_offset: int,
	line_offset: int,
	line_count:  int,
	insert_semicolon: bool,

	error_count: int,
}

Keyword :: struct {
	name: string,
	kind: Token_Kind,
}

KEYWORD_SLOT_COUNT :: 128

keyword_slots: [KEYWORD_SLOT_COUNT]Keyword
keyword_slots_once: sync.Once

keyword_slot_of :: #force_inline proc(text: string) -> int #no_bounds_check {
	return (int(text[0]) * 25 + int(text[1]) * 53 + int(text[len(text) - 1]) * 58 + len(text) * 21) & (KEYWORD_SLOT_COUNT - 1)
}

fill_keyword_slots :: proc() {
	for kind in Token_Kind.B_Keyword_Begin + Token_Kind(1) ..< Token_Kind.B_Keyword_End {
		name := tokenizer.tokens[kind]
		slot := &keyword_slots[keyword_slot_of(name)]
		assert(slot.name == "", "two keywords share a slot")
		slot^ = {name, kind}
	}
}

init_tokenizer :: proc(t: ^Tokenizer, src: string, path: string, err: Error_Handler) {
	t.src = src
	t.err = err
	t.ch = ' '
	t.offset = 0
	t.read_offset = 0
	t.line_offset = 0
	t.line_count = len(src) > 0 ? 1 : 0
	t.insert_semicolon = false
	t.error_count = 0
	t.path = path

	sync.once_do(&keyword_slots_once, fill_keyword_slots)

	advance_rune(t)
	if t.ch == utf8.RUNE_BOM {
		advance_rune(t)
	}
}

@(private)
offset_to_pos :: proc(t: ^Tokenizer, offset: int) -> Pos {
	line := t.line_count
	column := offset - t.line_offset + 1

	return Pos {
		file = t.path,
		offset = offset,
		line = line,
		column = column,
	}
}

token_error :: proc(t: ^Tokenizer, offset: int, msg: string, args: ..any) {
	pos := offset_to_pos(t, offset)
	if t.err != nil {
		t.err(pos, msg, ..args)
	}
	t.error_count += 1
}

read_rune :: proc (t: ^Tokenizer, offset := 0) -> (rune, int) {
	byte_offset := 0
	for i := 0 ; i <= offset; i += 1 {
		if t.read_offset + byte_offset >= len(t.src) {
			return 0, 0
		}
		r, w := rune(t.src[t.read_offset + byte_offset]), 1
		switch {
		case r == 0:
			token_error(t, t.offset, "illegal character NUL")
		case r >= utf8.RUNE_SELF:
			r, w = utf8.decode_rune_in_string(t.src[t.read_offset+byte_offset:])
			if r == utf8.RUNE_ERROR && w == 1 {
				token_error(t, t.offset, "illegal UTF-8 encoding")
			} else if r == utf8.RUNE_BOM && t.offset > 0 {
				token_error(t, t.offset, "illegal byte order mark")
			}
		}
		if i == offset {
			return r,w
		}
		byte_offset += w
	}

	return 0, 0
}

advance_rune :: proc(t: ^Tokenizer) #no_bounds_check {
	if t.read_offset < len(t.src) {
		t.offset = t.read_offset
		if t.ch == '\n' {
			t.line_offset = t.offset
			t.line_count += 1
		}
		if next := t.src[t.read_offset]; next != 0 && next < utf8.RUNE_SELF {
			t.read_offset += 1
			t.ch = rune(next)
			return
		}
		r, w := read_rune(t)
		t.read_offset += w
		t.ch = r
	} else {
		t.offset = len(t.src)
		if t.ch == '\n' {
			t.line_offset = t.offset
			t.line_count += 1
		}
		t.ch = -1
	}
}

peek_rune :: proc(t: ^Tokenizer, offset := 0) -> rune {
	r, _ := read_rune(t, offset)
	return r
}

peek_byte :: proc(t: ^Tokenizer, offset := 0) -> byte {
	if t.read_offset+offset < len(t.src) {
		return t.src[t.read_offset+offset]
	}
	return 0
}

skip_whitespace :: proc(t: ^Tokenizer) {
	for {
		switch t.ch {
		case ' ', '\t', '\r':
			skip_class(t, {.Blank})
		case '\n':
			if t.insert_semicolon {
				return
			}
			advance_rune(t)
		case:
			return
		}
	}
}

is_letter :: proc(r: rune) -> bool {
	if r < utf8.RUNE_SELF {
		return r >= 0 && .Letter in CHARACTER_CLASSES[r]
	}
	return unicode.is_letter(r)
}
is_digit :: proc(r: rune) -> bool {
	if r < utf8.RUNE_SELF {
		return '0' <= r && r <= '9'
	}
	return unicode.is_digit(r)
}

Character_Class :: enum u8 {
	Letter,
	Digit,
	Blank,
	Plain_Comment,
}

@(rodata)
CHARACTER_CLASSES := [256]bit_set[Character_Class; u8] {
	0 = {},
	1 ..= 8 = {.Plain_Comment},
	'\t' = {.Plain_Comment, .Blank},
	'\n' = {},
	11 ..= 12 = {.Plain_Comment},
	'\r' = {.Plain_Comment, .Blank},
	14 ..= 31 = {.Plain_Comment},
	' ' = {.Plain_Comment, .Blank},
	'!' ..= '/' = {.Plain_Comment},
	'0' ..= '9' = {.Plain_Comment, .Digit},
	':' ..= '@' = {.Plain_Comment},
	'A' ..= 'Z' = {.Plain_Comment, .Letter},
	'[' ..= '^' = {.Plain_Comment},
	'_' = {.Plain_Comment, .Letter},
	'`' = {.Plain_Comment},
	'a' ..= 'z' = {.Plain_Comment, .Letter},
	'{' ..= 127 = {.Plain_Comment},
}

skip_class :: #force_inline proc(t: ^Tokenizer, classes: bit_set[Character_Class; u8]) #no_bounds_check {
	next := t.read_offset
	for next < len(t.src) && CHARACTER_CLASSES[t.src[next]] & classes != {} {
		next += 1
	}
	t.read_offset = next
	advance_rune(t)
}

scan_comment :: proc(t: ^Tokenizer) -> string {
	offset := t.offset-1
	next := -1
	general: {
		if t.ch == '/' || t.ch == '!' {
			for t.ch != '\n' && t.ch >= 0 {
				skip_class(t, {.Plain_Comment})
			}

			next = t.offset
			if t.ch == '\n' {
				next += 1
			}
			break general
		}

		advance_rune(t)
		nest := 1
		for t.ch >= 0 && nest > 0 {
			ch := t.ch
			advance_rune(t)
			if ch == '/' && t.ch == '*' {
				nest += 1
			}

			if ch == '*' && t.ch == '/' {
				nest -= 1
				advance_rune(t)
				next = t.offset
				if nest == 0 {
					break general
				}
			}
		}

		token_error(t, offset, "comment not terminated")
	}

	lit := t.src[offset : t.offset]

	for len(lit) > 2 && lit[1] == '/' && lit[len(lit)-1] == '\r' {
		lit = lit[:len(lit)-1]
	}

	return string(lit)
}

scan_file_tag :: proc(t: ^Tokenizer) -> string {
	offset := t.offset - 1

	for t.ch != '\n' && t.ch != utf8.RUNE_EOF {
		if t.ch == '/' {
			next := peek_byte(t, 0)

			if next == '/' || next == '*' {
				break
			}
		}
		advance_rune(t)
	}

	return string(t.src[offset : t.offset])
}

scan_identifier :: proc(t: ^Tokenizer) -> string {
	offset := t.offset

	for is_letter(t.ch) || is_digit(t.ch) {
		skip_class(t, {.Letter, .Digit})
	}

	return string(t.src[offset : t.offset])
}

scan_string :: proc(t: ^Tokenizer, quote: rune) -> string {
	offset := t.offset-1

	exit : {
	if quote == '"' {
		if t.ch == '"' && peek_rune(t, 0) == '"' {
			advance_rune(t)
			advance_rune(t)
			for ;; {
				r : rune = t.ch
				if r < 0 {
					token_error(t, offset, "Triple-quote multi-line string literal not terminated")
					break
				}
				advance_rune(t)

				if r == quote && t.ch == '"' && peek_rune(t, 0) == '"' {
					advance_rune(t)
					advance_rune(t)
					break
				}
				if r == '\\' {
					scan_escape(t)
				}
			}
			break exit
		}
		for ;; {
			r : rune = t.ch
			if (r == '\n' || r < 0) {
				token_error(t, offset, "String literal not terminated")
				break
			}
			advance_rune(t)
			if (r == quote) {
				break
			}
			if (r == '\\') {
				scan_escape(t)
			}
		}
	} else {
		if (t.ch == '`' && peek_rune(t, 0) == '`') {
			advance_rune(t)
			advance_rune(t)
			for ;; {
				r : rune = t.ch
				if r < 0 {
					token_error(t, offset, "Triple-quote multi-line string literal not terminated")
					break
				}
				advance_rune(t)
				if r == quote && t.ch == '`' && peek_rune(t, 0) == '`' {
					advance_rune(t)
					advance_rune(t)
					break
				}
			}
			break exit
		}
		for ;; {
			r : rune = t.ch
			if (r < 0) {
				token_error(t, offset, "String literal not terminated")
				break
			}
			advance_rune(t)
			if (r == quote) {
				break
			}
		}
	}
	}

	return string(t.src[offset : t.offset])
}

scan_raw_string :: proc(t: ^Tokenizer) -> string {
	offset := t.offset-1

	triple_quoted := t.ch == rune('`') && peek_rune(t, 0) == rune('`')

	if triple_quoted {
		advance_rune(t)
		advance_rune(t)
	}

	for {
		ch := t.ch
		if ch == utf8.RUNE_EOF {
			token_error(t, offset, "raw string literal was not terminated")
			break
		}
		advance_rune(t)
		if ch == '`' {
			if !triple_quoted {
				break
			} else if (t.ch == '`' && peek_rune(t, 0) == '`') {
				advance_rune(t)
				advance_rune(t)
				break
			}
		}
	}

	return string(t.src[offset : t.offset])
}

digit_val :: proc(r: rune) -> int {
	switch r {
	case '0'..='9':
		return int(r-'0')
	case 'A'..='F':
		return int(r-'A' + 10)
	case 'a'..='f':
		return int(r-'a' + 10)
	}
	return 16
}

scan_escape :: proc(t: ^Tokenizer) -> bool {
	offset := t.offset

	n: int
	base, max: u32
	switch t.ch {
	case 'a', 'b', 'e', 'f', 'n', 't', 'v', 'r', '\\', '\'', '\"':
		advance_rune(t)
		return true

	case '0'..='7':
		n, base, max = 3, 8, 255
	case 'x':
		advance_rune(t)
		n, base, max = 2, 16, 255
	case 'u':
		advance_rune(t)
		n, base, max = 4, 16, utf8.MAX_RUNE
	case 'U':
		advance_rune(t)
		n, base, max = 8, 16, utf8.MAX_RUNE
	case:
		if t.ch < 0 {
			token_error(t, offset, "escape sequence was not terminated")
		} else {
			token_error(t, offset, "unknown escape sequence")
		}
		return false
	}

	x: u32
	for n > 0 {
		d := u32(digit_val(t.ch))
		for d >= base {
			if t.ch < 0 {
				token_error(t, t.offset, "escape sequence was not terminated")
			} else {
				token_error(t, t.offset, "illegal character %d in escape sequence", t.ch)
			}
			return false
		}

		x = x*base + d
		advance_rune(t)
		n -= 1
	}

	if x > max {
		token_error(t, offset, "escape sequence is an invalid Unicode code point")
		return false
	}
	return true
}

scan_rune :: proc(t: ^Tokenizer) -> string {
	offset := t.offset-1
	valid := true
	n := 0
	for {
		ch := t.ch
		if ch == '\n' || ch < 0 {
			if valid {
				token_error(t, offset, "rune literal not terminated")
				valid = false
			}
			break
		}
		advance_rune(t)
		if ch == '\'' {
			break
		}
		n += 1
		if ch == '\\' {
			if !scan_escape(t)  {
				valid = false
			}
		}
	}

	if valid && n != 1 {
		token_error(t, offset, "illegal rune literal")
	}

	return string(t.src[offset : t.offset])
}

scan_number :: proc(t: ^Tokenizer, seen_decimal_point: bool) -> (Token_Kind, string) {
	scan_mantissa :: proc(t: ^Tokenizer, base: int) {
		for digit_val(t.ch) < base || t.ch == '_' {
			advance_rune(t)
		}
	}
	is_valid_digits :: proc(s: string, base: int) -> bool {
		digit_count := 0
		for c in s {
			if c == '_' {
				continue
			}
			if digit_val(c) >= base {
				return false
			}
			digit_count += 1
		}
		return digit_count > 0
	}
	scan_exponent :: proc(t: ^Tokenizer, kind: ^Token_Kind) {
		if t.ch == 'e' || t.ch == 'E' {
			kind^ = .Float
			advance_rune(t)
			if t.ch == '-' || t.ch == '+' {
				advance_rune(t)
			}
			start := t.offset
			scan_mantissa(t, 16)
			if !is_valid_digits(t.src[start:t.offset], 10) {
				token_error(t, start, "illegal floating-point exponent")
			}
		}

		switch t.ch {
		case 'i', 'j', 'k':
			kind^ = .Imag
			advance_rune(t)
		}
	}
	scan_fraction :: proc(t: ^Tokenizer, kind: ^Token_Kind) -> (early_exit: bool) {
		if t.ch == '.' && peek_byte(t) == '.' {
			return true
		}
		if t.ch == '.' {
			kind^ = .Float
			advance_rune(t)
			scan_mantissa(t, 10)
		}
		return false
	}

	offset := t.offset
	kind := Token_Kind.Integer
	seen_point := seen_decimal_point

	if seen_point {
		offset -= 1
		kind = .Float
		scan_mantissa(t, 10)
		scan_exponent(t, &kind)
	} else {
		if t.ch == '0' {
			int_base :: proc(t: ^Tokenizer, kind: ^Token_Kind, base: int, msg: string) {
				advance_rune(t)
				start := t.offset
				scan_mantissa(t, 16)
				if start == t.offset {
					kind^ = .Invalid
					token_error(t, t.offset, msg)
					return
				}

				digits := t.src[start:t.offset]
				ok := is_valid_digits(digits, base)
				if base == 10 {
					for c, i in digits {
						if c == 'e' || c == 'E' {
							ok = is_valid_digits(digits[:i], 10) && is_valid_digits(digits[i+1:], 10)
							break
						}
					}
				}
				if !ok {
					token_error(t, t.offset, msg)
				}
			}

			advance_rune(t)
			switch t.ch {
			case 'b': int_base(t, &kind,  2, "illegal binary integer")
			case 'o': int_base(t, &kind,  8, "illegal octal integer")
			case 'd': int_base(t, &kind, 10, "illegal decimal integer")
			case 'z': int_base(t, &kind, 12, "illegal dozenal integer")
			case 'x': int_base(t, &kind, 16, "illegal hexadecimal integer")
			case 'h':
				kind = .Float
				prev := t.offset
				advance_rune(t)
				scan_mantissa(t, 16)
				if t.offset - prev <= 1 {
					kind = .Invalid
					token_error(t, t.offset, "illegal hexadecimal floating-point number")
				} else {
					sub := t.src[prev+1 : t.offset]
					digit_count := 0
					for d in sub {
						if d != '_' {
							digit_count += 1
						}
					}

					switch digit_count {
					case 4, 8, 16: break
					case:
						token_error(t, t.offset, "invalid hexadecimal floating-point number, expected 4, 8, or 16 digits, got %d", digit_count)
					}
				}

			case:
				seen_point = false
				scan_mantissa(t, 10)
				if t.ch == '.' {
					seen_point = true
					if scan_fraction(t, &kind) {
						return kind, string(t.src[offset : t.offset])
					}
				}
				scan_exponent(t, &kind)
				return kind, string(t.src[offset : t.offset])
			}
		}
	}

	scan_mantissa(t, 10)

	if scan_fraction(t, &kind) {
		return kind, string(t.src[offset : t.offset])
	}

	scan_exponent(t, &kind)

	return kind, string(t.src[offset : t.offset])
}

scan :: proc(t: ^Tokenizer) -> Token {
	skip_whitespace(t)
	for t.ch == '\\' {
		line := t.line_count
		t.insert_semicolon = false
		advance_rune(t)
		skip_whitespace(t)
		if t.line_count == line {
			token_error(t, t.offset, "expected a newline after \\")
		}
	}

	offset := t.offset

	kind: Token_Kind
	lit: string
	pos := offset_to_pos(t, offset)

	switch ch := t.ch; true {
	case is_letter(ch):
		lit = scan_identifier(t)
		kind = .Ident
		if len(lit) > 1 {
			if keyword := &keyword_slots[keyword_slot_of(lit)]; keyword.name == lit {
				kind = keyword.kind
			}
		}
	case '0' <= ch && ch <= '9':
		kind, lit = scan_number(t, false)
	case:
		advance_rune(t)
		switch ch {
		case -1:
			kind = .EOF
			if t.insert_semicolon {
				t.insert_semicolon = false
				kind = .Semicolon
				lit = "\n"
				return Token{kind, lit, pos}
			}
		case '\n':
			t.insert_semicolon = false
			kind = .Semicolon
			lit = "\n"

		case '\'':
			kind = .Rune
			lit = scan_rune(t)
		case '`':
			fallthrough
		case '"':
			kind = .String
			lit = scan_string(t, ch)

		case '.':
			kind = .Period
			switch t.ch {
			case '0'..='9':
				kind, lit = scan_number(t, true)
			case '.':
				advance_rune(t)
				kind = .Ellipsis
				switch t.ch {
				case '<':
					advance_rune(t)
					kind = .Range_Half
				case '=':
					advance_rune(t)
					kind = .Range_Full
				}
			}
		case '@': kind = .At
		case '$': kind = .Dollar
		case '?': kind = .Question
		case '^': kind = .Pointer
		case ';': kind = .Semicolon
		case ',': kind = .Comma
		case ':': kind = .Colon
		case '(': kind = .Open_Paren
		case ')': kind = .Close_Paren
		case '[': kind = .Open_Bracket
		case ']': kind = .Close_Bracket
		case '{': kind = .Open_Brace
		case '}': kind = .Close_Brace
		case '%':
			kind = .Mod
			switch t.ch {
			case '=':
				advance_rune(t)
				kind = .Mod_Eq
			case '%':
				advance_rune(t)
				kind = .Mod_Mod
				if t.ch == '=' {
					advance_rune(t)
					kind = .Mod_Mod_Eq
				}
			}
		case '*':
			kind = .Mul
			if t.ch == '=' {
				advance_rune(t)
				kind = .Mul_Eq
			} else if t.ch == '*' {
				advance_rune(t)
				kind = .Mul_Mul
			}
		case '=':
			kind = .Eq
			if t.ch == '=' {
				advance_rune(t)
				kind = .Cmp_Eq
			}
		case '~':
			kind = .Xor
			if t.ch == '=' {
				advance_rune(t)
				kind = .Xor_Eq
			}
		case '!':
			kind = .Not
			if t.ch == '=' {
				advance_rune(t)
				kind = .Not_Eq
			}
		case '+':
			kind = .Add
			switch t.ch {
			case '=':
				advance_rune(t)
				kind = .Add_Eq
			case '+':
				advance_rune(t)
				kind = .Increment
			}
		case '-':
			kind = .Sub
			switch t.ch {
			case '-':
				advance_rune(t)
				kind = .Decrement
				if t.ch == '-' {
					advance_rune(t)
					kind = .Undef
				}
			case '>':
				advance_rune(t)
				kind = .Arrow_Right
			case '=':
				advance_rune(t)
				kind = .Sub_Eq
			}
		case '#':
			kind = .Hash
			if t.ch == '!' {
				kind = .Comment
				lit = scan_comment(t)
			} else if t.ch == '+' {
				kind = .File_Tag
				lit = scan_file_tag(t)
			}
		case '/':
			kind = .Quo
			switch t.ch {
			case '/', '*':
				kind = .Comment
				lit = scan_comment(t)
			case '=':
				advance_rune(t)
				kind = .Quo_Eq
			}
		case '<':
			kind = .Lt
			switch t.ch {
			case '=':
				advance_rune(t)
				kind = .Lt_Eq
			case '<':
				advance_rune(t)
				kind = .Shl
				if t.ch == '=' {
					advance_rune(t)
					kind = .Shl_Eq
				}
			}
		case '>':
			kind = .Gt
			switch t.ch {
			case '=':
				advance_rune(t)
				kind = .Gt_Eq
			case '>':
				advance_rune(t)
				kind = .Shr
				if t.ch == '=' {
					advance_rune(t)
					kind = .Shr_Eq
				}
			}
		case '&':
			kind = .And
			switch t.ch {
			case '~':
				advance_rune(t)
				kind = .And_Not
				if t.ch == '=' {
					advance_rune(t)
					kind = .And_Not_Eq
				}
			case '=':
				advance_rune(t)
				kind = .And_Eq
			case '&':
				advance_rune(t)
				kind = .Cmp_And
				if t.ch == '=' {
					advance_rune(t)
					kind = .Cmp_And_Eq
				}
			}
		case '|':
			kind = .Or
			switch t.ch {
			case '=':
				advance_rune(t)
				kind = .Or_Eq
			case '|':
				advance_rune(t)
				kind = .Cmp_Or
				if t.ch == '=' {
					advance_rune(t)
					kind = .Cmp_Or_Eq
				}
			}
		case:
			if ch != utf8.RUNE_BOM {
				token_error(t, t.offset, "illegal character '%r': %d", ch, ch)
			}
			kind = .Invalid
		}
	}

	if .Insert_Semicolon in t.flags {
		#partial switch kind {
		case .Invalid, .Comment:

		case .Ident, .Context, .Typeid, .Break, .Continue, .Fallthrough, .Return,
		     .Integer, .Float, .Imag, .Rune, .String, .Undef,
		     .Question, .Pointer, .Close_Paren, .Close_Bracket, .Close_Brace,
		     .Increment, .Decrement, .Not, .Or_Return, .Or_Break, .Or_Continue:

			t.insert_semicolon = true
		case:
			t.insert_semicolon = false
			break
		}
	}

	if lit == "" {
		lit = string(t.src[offset : t.offset])
	}
	return Token{kind, lit, pos}
}
