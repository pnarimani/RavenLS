package compiler

import "core:strings"

Programs :: struct {
	names:        [dynamic]Program_Name,
	entry_points: int,
}

Program_Name :: struct {
	name:              string,
	lacks_entry_point: bool,
}

count_program :: proc(seen: ^Programs, header: Header) {
	if !header.is_included {
		return
	}
	if seen.names == nil {
		seen.names = make([dynamic]Program_Name, context.temp_allocator)
	}
	seen.entry_points += int(header.declares_main)
	for &known in seen.names {
		if known.name == header.package_name {
			known.lacks_entry_point ||= !header.declares_main
			return
		}
	}
	append(&seen.names, Program_Name{strings.clone(header.package_name, context.temp_allocator), !header.declares_main})
}

holds_programs :: proc(seen: Programs) -> bool {
	if len(seen.names) < 2 {
		return seen.entry_points > 1
	}
	incomplete := 0
	for known in seen.names {
		incomplete += int(known.lacks_entry_point)
	}
	return incomplete < 2
}
