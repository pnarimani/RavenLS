package workspace

import "core:os"
import "core:strings"

@(private = "file")
FILE_SCHEME :: "file://"

path_from_uri :: proc(uri: string, allocator := context.allocator) -> (path: string, is_file: bool) {
	if !strings.has_prefix(uri, FILE_SCHEME) {
		return strings.clone(uri, allocator), false
	}
	location := uri[len(FILE_SCHEME):]
	slash := strings.index_byte(location, '/')
	if slash < 0 {
		return strings.clone(uri, allocator), false
	}
	decoded := decode_percent_escapes(location[slash:], context.temp_allocator)
	when ODIN_OS == .Windows {
		if len(decoded) >= 3 && decoded[2] == ':' {
			decoded = decoded[1:]
		} else if slash > 0 {
			server := decode_percent_escapes(location[:slash], context.temp_allocator)
			decoded = strings.concatenate({"//", server, decoded}, context.temp_allocator)
		}
	}
	cleaned, _ := os.clean_path(decoded, allocator)
	return cleaned, true
}

uri_from_path :: proc(path: string, allocator := context.allocator) -> string {
	if !os.is_absolute_path(path) {
		return strings.clone(path, allocator)
	}
	uri := strings.builder_make(0, len(path) + 16, allocator)
	strings.write_string(&uri, FILE_SCHEME)
	written := path
	when ODIN_OS == .Windows {
		if !is_slash(path[0]) {
			strings.write_byte(&uri, '/')
		} else if len(path) > 1 && is_slash(path[1]) {
			written = path[2:]
		}
	}
	for i in 0 ..< len(written) {
		character := written[i]
		switch character {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '.', '_', '~', '/':
			strings.write_byte(&uri, character)
		case:
			if ODIN_OS == .Windows && character == '\\' {
				strings.write_byte(&uri, '/')
				continue
			}
			digits := "0123456789ABCDEF"
			strings.write_byte(&uri, '%')
			strings.write_byte(&uri, digits[character >> 4])
			strings.write_byte(&uri, digits[character & 15])
		}
	}
	return strings.to_string(uri)
}

@(private = "file")
decode_percent_escapes :: proc(text: string, allocator := context.allocator) -> string {
	if strings.index_byte(text, '%') < 0 {
		return text
	}
	decoded := strings.builder_make(0, len(text), allocator)
	for i := 0; i < len(text); i += 1 {
		if text[i] == '%' && i + 2 < len(text) {
			high, high_ok := hex_digit(text[i + 1])
			low, low_ok := hex_digit(text[i + 2])
			if high_ok && low_ok {
				strings.write_byte(&decoded, high << 4 | low)
				i += 2
				continue
			}
		}
		strings.write_byte(&decoded, text[i])
	}
	return strings.to_string(decoded)
}

@(private = "file")
hex_digit :: proc(character: byte) -> (value: byte, ok: bool) {
	switch character {
	case '0' ..= '9':
		return character - '0', true
	case 'a' ..= 'f':
		return character - 'a' + 10, true
	case 'A' ..= 'F':
		return character - 'A' + 10, true
	}
	return 0, false
}
