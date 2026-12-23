package strings

import "base:runtime"

Builder :: struct {
	buf: [dynamic]byte,
}

to_upper :: proc(s: string, allocator: runtime.Allocator) -> (res: string, err: bool) {
	return s, false
}

contains :: proc(s, substr: string) -> (res: bool) {
	return false
}

split :: proc {
	split_by_text,
	split_by_character,
}

split_by_text :: proc(s, sep: string) -> []string {
	return nil
}

split_by_character :: proc(s: string, sep: rune) -> []string {
	return nil
}

write_string :: proc(b: ^Builder, s: string) -> (n: int) {
	return 0
}
