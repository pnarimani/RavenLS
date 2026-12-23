package index

CLASS :: i32(1) << 20

Match :: enum i32 {
	None,
	Scattered,
	Words,
	Prefix,
	Same,
}

Pattern :: struct {
	text:   string,
	places: Pattern_Letters,
}

prepare_pattern :: proc(text: string) -> Pattern {
	return {text, letters_of_pattern(text)}
}

match_score :: proc(name: string, pattern: ^Pattern) -> i32 {
	if pattern.text == "" {
		return 0
	}
	score := fuzzy_score(name, pattern.text)
	if score == NO_MATCH {
		return NO_MATCH
	}
	return i32(match_of(name, pattern)) * CLASS + score
}

@(private = "file")
match_of :: proc(name: string, pattern: ^Pattern) -> Match {
	switch {
	case name == pattern.text:
		return .Same
	case has_folded_prefix(name, pattern.text):
		return .Prefix
	case match_words(name, pattern):
		return .Words
	}
	return .Scattered
}

@(private)
match_words :: proc(name: string, pattern: ^Pattern) -> bool #no_bounds_check {
	if len(pattern.text) > 64 {
		return false
	}
	reached, ending: u64
	previous := byte('_')
	for i in 0 ..< len(name) {
		character := name[i]
		from := ending << 1
		if i == 0 || starts_word(previous, character) {
			from |= reached << 1 | 1
		}
		ending = from & pattern.places[character]
		reached |= ending
		previous = character
	}
	return reached >> uint(len(pattern.text) - 1) & 1 != 0
}

@(private)
can_match_words :: #force_inline proc "contextless" (shape: ^Name_Shape, pattern: string, first: byte) -> bool #no_bounds_check {
	if shape.first_letter != first && shape.word_starts & letter_bit(first) == 0 {
		return false
	}
	for i in 1 ..< len(pattern) {
		if shape.word_starts & letter_bit(pattern[i]) == 0 && shape.pairs & pair_bit(pattern[i - 1], pattern[i]) == 0 {
			return false
		}
	}
	return true
}
