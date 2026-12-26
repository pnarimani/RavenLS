package pointer_parameters

import "../sema"
import "core:strings"

@(private)
Known :: enum {
	Unknown,
	Changes_Nothing,
	Fills_Its_First,
}

@(private = "file")
Library :: struct {
	directory: string,
	reads:     []string,
	fills:     []string,
}

@(private = "file")
LIBRARIES := []Library {
	{
		"base/runtime",
		{"make*", "new", "new_clone", "delete", "delete_string*", "delete_cstring*", "delete_slice", "delete_dynamic_array", "delete_map", "delete_soa*", "free", "free_all", "assert*", "ensure*", "panic*", "unimplemented*", "DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD", "default_temp_allocator_temp_begin", "default_temp_allocator_temp_end"},
		{"append*", "non_zero_append*", "inject_at*", "assign_at*", "resize*", "non_zero_resize*", "reserve*", "non_zero_reserve*", "shrink*", "clear*", "pop*", "unordered_remove*", "ordered_remove*", "remove_range*", "delete_key", "map_insert", "map_upsert", "map_entry", "copy*", "incl*", "excl*"},
	},
	{
		"core/strings",
		{"builder_make*", "builder_destroy", "builder_len", "builder_cap", "to_string", "to_cstring", "clone*", "has_prefix", "has_suffix", "contains*", "index*", "last_index*", "count", "equal_fold", "compare", "trim*", "split*", "fields*", "join", "concatenate", "repeat", "replace*", "to_lower", "to_upper", "to_snake_case", "to_pascal_case", "cut", "truncate_to_*"},
		{"write_*", "builder_reset", "builder_grow", "pop_byte", "pop_rune"},
	},
	{
		"core/fmt",
		{"print*", "eprint*", "tprint*", "aprint*", "caprint*", "ctprint*"},
		{"sbprint*", "bprint*"},
	},
	{
		"core/slice",
		{"contains", "linear_search*", "binary_search*", "equal", "simple_equal", "first*", "last*", "clone*", "is_empty", "min*", "max*", "count*", "all_of*", "any_of*", "has_prefix", "has_suffix", "length"},
		{"sort*", "stable_sort*", "reverse*", "fill", "zero", "rotate_*", "swap*"},
	},
	{"core/log", {"debug*", "info*", "warn*", "error*", "fatal*"}, nil},
	{"core/strconv", {"parse_*", "atoi", "atof"}, {"append_*", "write_*"}},
	{"core/unicode", {"*"}, nil},
	{"core/unicode/utf8", {"*"}, nil},
	{"core/math", {"*"}, nil},
	{"core/math/bits", {"*"}, nil},
	{"core/math/linalg", {"*"}, nil},
	{"core/os", {"base", "dir", "ext", "long_ext", "stem", "short_stem", "join_path", "split_path", "clean_path", "is_dir", "is_file", "exists", "read_entire_file*"}, nil},
}

@(private)
known_as :: proc(analysis: ^Analysis, symbol: ^sema.Symbol) -> Known {
	library, is_known := library_of(analysis, symbol)
	switch {
	case !is_known:
	case matches(library.fills, symbol.name):
		return .Fills_Its_First
	case matches(library.reads, symbol.name):
		return .Changes_Nothing
	}
	return .Unknown
}

@(private)
is_making :: proc(analysis: ^Analysis, symbol: ^sema.Symbol) -> bool {
	library, is_known := library_of(analysis, symbol)
	if !is_known {
		return false
	}
	switch library.directory {
	case "base/runtime":
		return strings.has_prefix(symbol.name, "make") || symbol.name == "new" || symbol.name == "new_clone"
	case "core/strings":
		return strings.has_prefix(symbol.name, "builder_make") || strings.has_prefix(symbol.name, "clone")
	case "core/slice":
		return strings.has_prefix(symbol.name, "clone")
	}
	return false
}

@(private = "file")
library_of :: proc(analysis: ^Analysis, symbol: ^sema.Symbol) -> (library: Library, ok: bool) {
	if symbol.package_ == nil || analysis.odin_root == "" || !strings.has_prefix(symbol.package_.directory, analysis.odin_root) {
		return
	}
	path, _ := strings.replace_all(strings.trim(symbol.package_.directory[len(analysis.odin_root):], "/\\"), "\\", "/", context.temp_allocator)
	for candidate in LIBRARIES {
		if candidate.directory == path {
			return candidate, true
		}
	}
	return
}

@(private = "file")
matches :: proc(patterns: []string, name: string) -> bool {
	for pattern in patterns {
		prefix := strings.trim_suffix(pattern, "*")
		if strings.has_prefix(name, prefix) if len(prefix) < len(pattern) else name == pattern {
			return true
		}
	}
	return false
}
