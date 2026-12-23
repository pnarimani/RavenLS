package completion

import "core:slice"
import "core:strings"

@(private = "file")
Directive :: struct {
	name: string,
	call: string,
}

@(private = "file", rodata)
CHECKS := []Directive{{"assert", "assert($1)$0"}, {"panic", "panic(\"$1\")$0"}}

@(private = "file", rodata)
STATEMENTS := []Directive {
	{"partial", ""},
	{"bounds_check", ""},
	{"no_bounds_check", ""},
	{"type_assert", ""},
	{"no_type_assert", ""},
	{"force_inline", ""},
	{"force_no_inline", ""},
	{"must_tail", ""},
	{"unroll", ""},
	{"reverse", ""},
}

@(private = "file", rodata)
EXPRESSIONS := []Directive {
	{"load", "load(\"$1\")$0"},
	{"config", "config($1, $2)$0"},
	{"defined", "defined($1)$0"},
	{"file", ""},
	{"directory", ""},
	{"line", ""},
	{"procedure", ""},
	{"location", "location($1)$0"},
	{"caller_location", ""},
	{"caller_expression", ""},
	{"exists", "exists(\"$1\")$0"},
	{"load_directory", "load_directory(\"$1\")$0"},
	{"load_hash", "load_hash(\"$1\", \"$2\")$0"},
	{"hash", "hash($1, \"$2\")$0"},
	{"branch_location", ""},
	{"force_inline", ""},
	{"force_no_inline", ""},
	{"must_tail", ""},
	{"no_bounds_check", ""},
	{"bounds_check", ""},
	{"type", ""},
}

@(private = "file", rodata)
TYPES := []Directive{{"type", ""}, {"soa", ""}, {"simd", ""}, {"sparse", ""}, {"row_major", ""}, {"column_major", ""}}

@(private = "file", rodata)
STRUCTS := []Directive {
	{"packed", ""},
	{"align", "align($1)$0"},
	{"raw_union", ""},
	{"no_copy", ""},
	{"all_or_none", ""},
	{"simple", ""},
	{"min_field_align", "min_field_align($1)$0"},
	{"max_field_align", "max_field_align($1)$0"},
}

@(private = "file", rodata)
UNIONS := []Directive{{"no_nil", ""}, {"shared_nil", ""}, {"align", "align($1)$0"}}

@(private = "file", rodata)
PARAMETERS := []Directive{{"any_int", ""}, {"by_ptr", ""}, {"no_alias", ""}, {"no_capture", ""}, {"const", ""}, {"c_vararg", ""}, {"no_broadcast", ""}}

@(private = "file", rodata)
FIELDS := []Directive{{"subtype", ""}}

@(private = "file", rodata)
RESULTS := []Directive {
	{"optional_ok", ""},
	{"optional_allocator_error", ""},
	{"bounds_check", ""},
	{"no_bounds_check", ""},
	{"type_assert", ""},
	{"no_type_assert", ""},
}

@(private = "file", rodata)
FILE_TAGS := []Directive {
	{"+build", ""},
	{"+feature", ""},
	{"+private", ""},
	{"+vet", ""},
	{"+lazy", ""},
	{"+test", ""},
	{"+ignore", ""},
	{"+analysis", ""},
	{"+no-instrumentation", ""},
	{"+build-project-name", ""},
}

@(private)
offer_directives :: proc(c: ^Completer) {
	hash := len(c.lexemes) - 1
	if is_above_package(c) {
		add_directives(c, FILE_TAGS)
		return
	}
	given := make([dynamic]string, context.temp_allocator)
	anchor := hash - 1
	for anchor >= 0 {
		name := anchor
		if c.lexemes[anchor].kind == .Close_Paren && c.lexemes[anchor].bracket == .Directive_Call {
			name = c.lexemes[anchor].partner - 1
		}
		if !is_directive(c, name) {
			break
		}
		append(&given, text_of(c, c.lexemes[name]))
		anchor = name - 2
	}
	#partial switch kind_at(c, anchor) {
	case .Struct:
		add_directives(c, STRUCTS, given[:])
		return
	case .Union:
		add_directives(c, UNIONS, given[:])
		return
	}
	#partial switch slot_after(c, anchor) {
	case .Top_Level:
		add_directives(c, CHECKS)
	case .Statement:
		add_directives(c, STATEMENTS, given[:])
		add_directives(c, CHECKS)
	case .Definition:
		add_directives(c, EXPRESSIONS, given[:])
		add_directives(c, TYPES[1:])
	case .Expression, .Argument, .Literal, .Case:
		add_directives(c, EXPRESSIONS, given[:])
	case .Type:
		add_directives(c, TYPES, given[:])
	case .Parameter:
		add_directives(c, PARAMETERS, given[:])
	case .Struct_Field:
		add_directives(c, FIELDS, given[:])
	case .Operator:
		if innermost(c).declaring == .Proc {
			add_directives(c, RESULTS, given[:])
		}
	}
}

@(private)
is_above_package :: proc(c: ^Completer) -> bool {
	return strings.has_prefix(strings.trim_left_space(c.text[c.end:]), "package ") && len(c.levels) == 1
}

@(private = "file")
add_directives :: proc(c: ^Completer, directives: []Directive, given: []string = nil) {
	expands := c.ctx.client.capabilities.text_document.completion.completion_item.snippets
	for directive, i in directives {
		if slice.contains(given, directive.name) {
			continue
		}
		is_call := expands && directive.call != ""
		offer(c, {
			label   = directive.name,
			kind    = .Keyword,
			insert  = directive.call if is_call else directive.name,
			snippet = is_call,
			order   = i32(i),
		})
	}
}
