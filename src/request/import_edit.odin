package request

import "core:strings"

group_of_import :: proc(path: string) -> int {
	place := place_of_import(path)
	return 0 if place == 1 else place
}

place_of_import :: proc(path: string) -> int {
	colon := strings.index_byte(path, ':')
	if colon < 0 {
		return 4
	}
	switch path[:colon] {
	case "base":
		return 0
	case "core":
		return 1
	case "vendor":
		return 2
	}
	return 3
}
