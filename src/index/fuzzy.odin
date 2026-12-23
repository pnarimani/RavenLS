package index

import "base:intrinsics"

@(private)
MAX_PATTERN_LENGTH :: 1024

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
Name_Shape :: struct {
	word_starts:  u64,
	pairs:        u64,
	first_letter: byte,
	length:       u8,
}

@(private)
letters_in :: proc "contextless" (name: string) -> (letters: u64) {
	for i in 0 ..< len(name) {
		letters |= letter_bit(name[i])
	}
	return
}

@(private)
shape_of_name :: proc(name: string) -> Name_Shape {
	shape := Name_Shape{first_letter = fold(name[0]), length = u8(min(len(name), int(max(u8))))}
	for i in 1 ..< len(name) {
		shape.pairs |= pair_bit(name[i - 1], name[i])
		if starts_word(name[i - 1], name[i]) {
			shape.word_starts |= letter_bit(name[i])
		}
	}
	return shape
}

@(private)
highest_score :: proc "contextless" (shape: ^Name_Shape, pattern: string) -> i32 #no_bounds_check {
	if len(pattern) == 0 {
		return 0
	}
	best := i32(len(pattern) * (EACH_LETTER + SAME_CASE))
	is_in_one_piece := len(pattern) >= SHORTEST_PIECE
	for i in 0 ..< len(pattern) {
		if shape.word_starts & letter_bit(pattern[i]) != 0 {
			best += START_OF_WORD
		}
		if i > 0 {
			if shape.pairs & pair_bit(pattern[i - 1], pattern[i]) != 0 {
				best += NEXT_LETTER
			} else {
				is_in_one_piece = false
			}
		}
	}
	if shape.first_letter == fold(pattern[0]) {
		best += START_OF_NAME
	}
	if is_in_one_piece {
		best += IN_ONE_PIECE
	}
	if int(shape.length) == min(len(pattern), int(max(u8))) {
		best += WHOLE_NAME
	}
	return best * 4 - i32(clamp(int(shape.length) - len(pattern), 0, 40))
}

@(private)
Pattern_Letters :: [256]u64

@(private)
letters_of_pattern :: proc(pattern: string) -> (places: Pattern_Letters) {
	for i in 0 ..< min(len(pattern), 64) {
		letter := fold(pattern[i])
		places[letter] |= 1 << uint(i)
		if letter >= 'a' && letter <= 'z' {
			places[letter - 32] |= 1 << uint(i)
		}
	}
	return
}

@(private)
highest_score_of_letters :: proc "contextless" (name, pattern: string, places: ^Pattern_Letters) -> i32 #no_bounds_check {
	if len(pattern) < 2 || len(pattern) > 64 {
		return max(i32)
	}
	in_order: u64
	for i in 0 ..< len(name) {
		in_order |= (in_order << 1 | 1) & places[name[i]]
	}
	if in_order >> uint(len(pattern) - 1) & 1 == 0 {
		return NO_MATCH
	}
	next_to, starting, both, start_count, before, has_begun: u64
	leading := i32(0)
	is_after_underscore, is_after_upper := u64(0), u64(1)
	for i in 0 ..< len(name) {
		character := name[i]
		upper := u64(is_upper(character))
		underscore := u64(character == '_')
		is_start := is_after_underscore & (underscore ~ 1) | upper & (is_after_upper ~ 1)
		here := places[character]
		has_begun |= here & 1
		leading += i32(has_begun ~ 1)
		adjacent := before << 1 & here
		next_to |= adjacent
		starting |= here & -is_start
		both |= adjacent & -is_start
		start_count += is_start & u64(here != 0)
		before = here
		is_after_underscore, is_after_upper = underscore, upper
	}
	best := i32(len(pattern) * (EACH_LETTER + SAME_CASE))
	best += i32(intrinsics.count_ones(next_to)) * NEXT_LETTER
	best += i32(intrinsics.count_ones(both)) * START_OF_WORD
	best += i32(min(intrinsics.count_ones(starting & ~next_to &~ 1), start_count)) * START_OF_WORD
	if places[name[0]] & 1 != 0 {
		best += START_OF_NAME
	} else {
		best -= min(leading, MAX_GAP) * GAP
		best += START_OF_WORD if starting & 1 != 0 else 0
	}
	if len(pattern) >= SHORTEST_PIECE && intrinsics.count_ones(next_to) == u64(len(pattern) - 1) {
		best += IN_ONE_PIECE
	}
	if len(name) == len(pattern) {
		best += WHOLE_NAME
	}
	return best * 4 - i32(min(len(name) - len(pattern), 40))
}

@(private)
fuzzy_score :: proc "contextless" (name, pattern: string) -> i32 #no_bounds_check {
	if len(pattern) == 0 {
		return 0
	}
	if len(pattern) > len(name) || len(pattern) > MAX_PATTERN_LENGTH || !has_letters_in_order(name, pattern) {
		return NO_MATCH
	}
	best_before, ending_before: [MAX_PATTERN_LENGTH]i32 = ---, ---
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
		} else if starts_word(previous, character) {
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

@(private)
has_piece :: proc "contextless" (name, pattern: string) -> bool #no_bounds_check {
	if len(name) < len(pattern) {
		return false
	}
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
starts_word :: #force_inline proc "contextless" (previous, character: byte) -> bool {
	return previous == '_' && character != '_' || is_upper(character) && !is_upper(previous)
}

@(private = "file")
is_upper :: #force_inline proc "contextless" (character: byte) -> bool {
	return character >= 'A' && character <= 'Z'
}

@(private = "file")
letter_bit :: #force_inline proc "contextless" (character: byte) -> u64 {
	return 1 << (fold(character) & 63)
}

@(private = "file")
pair_bit :: #force_inline proc "contextless" (first, second: byte) -> u64 {
	return 1 << (((u64(fold(first)) << 8 | u64(fold(second))) * 0x9E3779B97F4A7C15) >> 58)
}
