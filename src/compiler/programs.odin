package compiler

Programs :: struct {
	entry_points: int,
}

count_program :: proc(seen: ^Programs, header: Header) {
	seen.entry_points += int(header.is_included && header.declares_main)
}

holds_programs :: proc(seen: Programs) -> bool {
	return seen.entry_points > 1
}
