package index

import "core:strconv"
import "core:strings"

@(private)
MAX_TYPE_DEPTH :: 16

@(private)
FNV_START :: u64(0xcbf29ce484222325)

@(private)
hash_text :: #force_inline proc "contextless" (content: string, seed := FNV_START) -> u64 #no_bounds_check {
	hash := seed
	for i in 0 ..< len(content) {
		hash = (hash ~ u64(content[i])) * 0x100000001b3
	}
	return hash
}

@(private)
shape_keys :: proc(form: string, keys: ^[MAX_TYPE_DEPTH + 1]u64) -> (count: int) {
	hash := FNV_START
	rest := form
	count = 1
	for {
		constructor, length := constructor_of(rest)
		if length == 0 || count == len(keys) {
			break
		}
		keys[count] = hash_text(ANYTHING, hash)
		count += 1
		hash = hash_text(constructor, hash)
		rest = rest[length:]
	}
	leaf := rest[:length_of_name(rest)]
	keys[0] = hash_text(leaf, hash)
	if leaf != ANYTHING && count < len(keys) {
		keys[count] = hash_text(ANYTHING, hash)
		count += 1
	}
	return
}

@(private)
shape_key :: proc(form: string) -> u64 {
	keys: [MAX_TYPE_DEPTH + 1]u64
	shape_keys(form, &keys)
	return keys[0]
}

@(private)
type_accepts :: proc(pattern, type: string) -> bool {
	rest_of_pattern, rest_of_type := pattern, type
	return accept_type(&rest_of_pattern, &rest_of_type) && rest_of_pattern == "" && rest_of_type == ""
}

@(private)
constructor_of :: proc(form: string) -> (constructor: string, length: int) {
	switch {
	case strings.has_prefix(form, "^"):
		return "^", 1
	case strings.has_prefix(form, "#soa"):
		return "#soa", 4
	case strings.has_prefix(form, "#simd"):
		return "#simd", 5
	case strings.has_prefix(form, "["):
		end := strings.index_byte(form, ']') + 1
		inside := form[1:max(1, end - 1)]
		switch {
		case inside == "" || inside == "^" || inside == "dynamic":
			return form[:end], end
		case strings.has_prefix(inside, "dynamic;"):
			return "[dynamic;]", end
		}
		return "[N]", end
	}
	return
}

@(private)
length_of_name :: proc(form: string) -> int {
	end := 0
	if strings.has_prefix(form, `"`) {
		end = strings.index_byte(form[1:], '"') + 2
	}
	for end < len(form) {
		switch form[end] {
		case '(', ')', '[', ']', ',', ';', '^':
			return end
		}
		end += 1
	}
	return end
}

@(private = "file")
accept_type :: proc(pattern, type: ^string) -> bool {
	if strings.has_prefix(pattern^, ANYTHING) {
		pattern^ = pattern[1:]
		return skip_type(type)
	}
	pattern_constructor, pattern_length := constructor_of(pattern^)
	type_constructor, type_length := constructor_of(type^)
	if pattern_constructor != type_constructor {
		return false
	}
	if pattern_length > 0 {
		written_pattern, written_type := pattern[:pattern_length], type[:type_length]
		if written_pattern != written_type && !strings.contains(written_pattern, ANYTHING) {
			return false
		}
		pattern^ = pattern[pattern_length:]
		type^ = type[type_length:]
		return accept_type(pattern, type)
	}
	name := pattern[:length_of_name(pattern^)]
	if name == "" || name != type[:length_of_name(type^)] {
		return false
	}
	pattern^ = pattern[len(name):]
	type^ = type[len(name):]
	if strings.has_prefix(type^, "(") && !strings.has_prefix(pattern^, "(") {
		return skip_group(type)
	}
	if strings.has_prefix(pattern^, "(") || strings.has_prefix(pattern^, "[") {
		has_element := pattern[0] == '['
		accept_group(pattern, type) or_return
		if has_element && (name == "map" || name == "matrix") {
			return accept_type(pattern, type)
		}
	}
	return true
}

@(private = "file")
accept_group :: proc(pattern, type: ^string) -> bool {
	for {
		if pattern^ == "" || type^ == "" || pattern[0] != type[0] {
			return false
		}
		is_end := pattern[0] == ']' || pattern[0] == ')'
		pattern^ = pattern[1:]
		type^ = type[1:]
		if is_end {
			return true
		}
		accept_type(pattern, type) or_return
	}
}

@(private = "file")
skip_type :: proc(type: ^string) -> bool {
	for {
		_, length := constructor_of(type^)
		if length == 0 {
			break
		}
		type^ = type[length:]
	}
	name := type[:length_of_name(type^)]
	if name == "" {
		return false
	}
	type^ = type[len(name):]
	if strings.has_prefix(type^, "(") {
		return skip_group(type)
	}
	if strings.has_prefix(type^, "[") {
		skip_group(type) or_return
		if name == "map" || name == "matrix" {
			return skip_type(type)
		}
	}
	return true
}

@(private = "file")
skip_group :: proc(type: ^string) -> bool {
	for {
		if type^ == "" {
			return false
		}
		is_end := type[0] == ']' || type[0] == ')'
		type^ = type[1:]
		if is_end {
			return true
		}
		skip_type(type) or_return
	}
}

@(private)
is_only_a_shape :: proc(type: string) -> bool {
	for rest := type; rest != ""; {
		length := max(1, length_of_name(rest))
		switch rest[:length] {
		case ANYTHING, "proc", "struct", "union", "enum", "bit_field":
			return true
		}
		rest = rest[length:]
	}
	return false
}

@(private)
with_arguments :: proc(type, instance: string) -> string {
	if !strings.contains(type, ANYTHING) {
		return type
	}
	arguments := make([dynamic]string, context.temp_allocator)
	rest := instance[length_of_name(instance):]
	for strings.has_prefix(rest, "(") || strings.has_prefix(rest, ",") {
		argument := rest[1:]
		rest = argument
		if !skip_type(&rest) {
			break
		}
		append(&arguments, argument[:len(argument) - len(rest)])
	}
	written := strings.builder_make(context.temp_allocator)
	for start := 0; start < len(type); {
		if type[start] != ANYTHING[0] {
			strings.write_byte(&written, type[start])
			start += 1
			continue
		}
		end := start + 1
		for end < len(type) && type[end] >= '0' && type[end] <= '9' {
			end += 1
		}
		number, is_numbered := strconv.parse_int(type[start + 1:end])
		strings.write_string(&written, arguments[number] if is_numbered && number < len(arguments) else ANYTHING)
		start = end
	}
	return strings.to_string(written)
}
