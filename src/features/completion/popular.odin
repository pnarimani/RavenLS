package completion

import "core:strings"

@(private = "file")
STRINGS := []string{"len", "split", "contains", "has_prefix", "has_suffix", "trim_space", "to_lower", "to_upper", "split_lines", "index", "replace_all", "trim_prefix", "trim_suffix", "trim", "fields", "clone", "last_index", "index_byte", "partition", "split_iterator", "split_lines_iterator", "equal_fold", "count", "parse_int", "parse_f64", "parse_bool", "rune_count", "repeat"}

@(private = "file")
CSTRINGS := []string{"len", "clone_from_cstring", "clone_from", "delete"}

@(private = "file")
BYTES := []string{"len", "copy", "delete", "clone", "equal", "contains", "index_byte", "has_prefix", "has_suffix", "split", "trim_space", "index", "compare", "trim", "fill", "reverse"}

@(private = "file")
SLICES := []string{"len", "sort", "sort_by", "contains", "clone", "reverse", "linear_search", "binary_search", "copy", "delete", "equal", "max", "min", "first", "last", "fill", "unique", "filter", "mapper", "reduce"}

@(private = "file")
DYNAMIC_ARRAYS := []string{"append", "len", "clear", "pop", "resize", "reserve", "ordered_remove", "unordered_remove", "inject_at", "delete", "sort", "sort_by", "contains", "cap", "assign_at", "clone", "reverse", "linear_search", "pop_front", "copy"}

@(private = "file")
MAPS := []string{"len", "delete_key", "delete", "map_insert", "map_entry", "clear", "cap", "map_keys", "map_values", "map_entries"}

@(private = "file")
INTEGERS := []string{"min", "max", "clamp", "abs"}

@(private = "file")
FLOATS := []string{"abs", "min", "max", "clamp", "floor", "ceil", "round", "sqrt", "pow", "sin", "cos", "atan2", "tan", "exp", "ln", "sign", "mod", "is_nan", "is_inf"}

@(private = "file")
VECTORS := []string{"len", "dot", "cross", "normalize", "length", "distance", "lerp", "length2", "reflect"}

@(private = "file")
MATRICES := []string{"determinant", "inverse", "adjugate"}

@(private = "file")
RUNES := []string{"is_space", "is_digit", "is_letter", "to_lower", "to_upper", "is_alpha", "is_upper", "is_lower", "encode_rune"}

@(private = "file")
BUILDERS := []string{"write_string", "to_string", "write_byte", "write_rune", "builder_destroy", "builder_reset", "builder_len", "write_int"}

@(private = "file")
POINTERS := []string{"free"}

@(private)
PRINTS := []string{"println", "tprint", "printfln", "tprintf", "printf"}

@(private)
is_scalar :: proc(form: string) -> bool {
	switch form {
	case "int", "uint", "uintptr", "i8", "i16", "i32", "i64", "i128", "u8", "u16", "u32", "u64", "u128", "f16", "f32", "f64", "rune", "bool":
		return true
	}
	return false
}

@(private = "file")
is_of_library :: proc(form, ending: string) -> bool {
	slashed, _ := strings.replace_all(form, "\\", "/", context.temp_allocator)
	return strings.has_suffix(slashed, ending)
}

@(private)
popular_names :: proc(form: string) -> []string {
	value := strings.trim_left(form, "^")
	switch {
	case form == "rawptr" || value != form && is_scalar(value):
		return POINTERS
	case value == "string":
		return STRINGS
	case value == "cstring":
		return CSTRINGS
	case is_of_library(value, `/core/strings".Builder`):
		return BUILDERS
	case strings.has_prefix(value, "[dynamic"):
		return DYNAMIC_ARRAYS
	case strings.has_prefix(value, "map["):
		return MAPS
	case strings.has_prefix(value, "["):
		element := value[strings.index_byte(value, ']') + 1:]
		if element == "u8" {
			return BYTES
		}
		return VECTORS if !strings.has_prefix(value, "[]") && (element == "f32" || element == "f64") else SLICES
	case value == "f16" || value == "f32" || value == "f64":
		return FLOATS
	case value == "rune":
		return RUNES
	case is_scalar(value):
		return INTEGERS
	case strings.has_prefix(value, "matrix["):
		return MATRICES
	}
	return POINTERS if value != form else nil
}
