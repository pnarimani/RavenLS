package compiler

import "core:strings"

Programs :: struct {
	package_name: string,
	is_mixed:     bool,
	entry_points: int,
}

count_program :: proc(seen: ^Programs, header: Header) {
	if !header.is_included {
		return
	}
	if seen.package_name == "" {
		seen.package_name = strings.clone(header.package_name, context.temp_allocator)
	}
	seen.is_mixed ||= header.package_name != seen.package_name
	seen.entry_points += int(header.declares_main)
}

holds_programs :: proc(seen: Programs) -> bool {
	return seen.is_mixed || seen.entry_points > 1
}
