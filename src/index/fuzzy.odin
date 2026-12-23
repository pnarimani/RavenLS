package index

@(private)
MAX_PATTERN_LENGTH :: 64

@(private)
NO_MATCH :: min(i32) / 2

@(private = "file")
EACH_LETTER :: 16
@(private = "file")
SAME_CASE :: 1
@(private = "file")
START_OF_NAME :: 14
@(private = "file")
START_OF_WORD :: 10
@(private = "file")
NEXT_LETTER :: 12
@(private = "file")
GAP :: 1
@(private = "file")
MAX_GAP :: 6
@(private = "file")
WHOLE_NAME :: 24
@(private = "file")
IN_ONE_PIECE :: 24
@(private = "file")
SHORTEST_PIECE :: 3

@(private)
letters_in :: proc "contextless" (name: string) -> (letters: u64) #no_bounds_check {
	for i in 0 ..< len(name) {
		letters |= letter_bit(name[i])
	}
	return
}

@(private)
fuzzy_score :: proc "contextless" (name, pattern: string) -> i32 #no_bounds_check {
	if len(pattern) == 0 {
		return 0
	}
	if len(pattern) > len(name) || len(pattern) > MAX_PATTERN_LENGTH || !has_letters_in_order(name, pattern) {
		return NO_MATCH
	}
	best_before, ending_before: [MAX_PATTERN_LENGTH]i32
	for i in 0 ..< len(pattern) {
		best_before[i] = NO_MATCH
		ending_before[i] = NO_MATCH
	}
	best := i32(NO_MATCH)
	previous: byte
	for i in 0 ..< len(name) {
		character := name[i]
		folded := fold(character)
		bonus := i32(EACH_LETTER)
		if i == 0 {
			bonus += START_OF_NAME
		} else if previous == '_' && character != '_' || is_upper(character) && !is_upper(previous) {
			bonus += START_OF_WORD
		}
		for j := min(i, len(pattern) - 1); j >= 0; j -= 1 {
			ending := i32(NO_MATCH)
			if folded == fold(pattern[j]) {
				gained := bonus + (SAME_CASE if character == pattern[j] else 0)
				if j == 0 {
					ending = gained - i32(min(i, MAX_GAP)) * GAP
				} else {
					ending = gained + max(best_before[j - 1], ending_before[j - 1] + NEXT_LETTER)
				}
			}
			best_before[j] = max(best_before[j] - GAP, ending_before[j])
			ending_before[j] = ending
		}
		best = max(best, ending_before[len(pattern) - 1])
		previous = character
	}
	if best < 0 {
		return NO_MATCH
	}
	if len(name) == len(pattern) {
		best += WHOLE_NAME
	}
	if len(pattern) >= SHORTEST_PIECE && has_piece(name, pattern) {
		best += IN_ONE_PIECE
	}
	return best * 4 - i32(min(len(name) - len(pattern), 40))
}

@(private = "file")
has_letters_in_order :: proc "contextless" (name, pattern: string) -> bool #no_bounds_check {
	matched := 0
	for i in 0 ..< len(name) {
		if fold(name[i]) == fold(pattern[matched]) {
			matched += 1
			if matched == len(pattern) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
has_piece :: proc "contextless" (name, pattern: string) -> bool #no_bounds_check {
	search: for start in 0 ..= len(name) - len(pattern) {
		for i in 0 ..< len(pattern) {
			if fold(name[start + i]) != fold(pattern[i]) {
				continue search
			}
		}
		return true
	}
	return false
}

@(private = "file")
is_upper :: #force_inline proc "contextless" (character: byte) -> bool {
	return character >= 'A' && character <= 'Z'
}

@(private = "file")
letter_bit :: #force_inline proc "contextless" (character: byte) -> u64 {
	return 1 << (fold(character) & 63)
}
