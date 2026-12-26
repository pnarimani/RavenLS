package completion

import "../../documentation"
import "../../trace"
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
	{"reverse", ""},
}

@(private = "file", rodata)
LABELLED := []Directive{{"partial", ""}, {"reverse", ""}}

@(private = "file", rodata)
UNROLLS := []Directive{{"unroll", "unroll for $1 in $2 {\n\t$0\n}"}, {"unroll(N)", "unroll(${1:4}) for $2 in $3 {\n\t$0\n}"}}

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
	{"type", ""},
}

@(private = "file", rodata)
TYPES := []Directive{{"type", ""}, {"soa", ""}, {"simd", ""}, {"sparse", ""}, {"row_major", ""}, {"column_major", ""}}

@(private = "file", rodata)
STRUCTS := []Directive {
	{"packed", ""},
	{"align", "align($1)$0"},
	{"raw_union", ""},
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
FIELDS := []Directive{{"subtype", ""}, {"soa_split", ""}}

@(private = "file", rodata)
ASM_DIRECTIVES := []Directive {
	{"align_stack", ""},
	{"clobber", "clobber $1"},
	{"preserve", "preserve $1"},
	{"pure", ""},
	{"volatile", ""},
}

@(private = "file", rodata)
RESULTS := []Directive {
	{"optional_ok", ""},
	{"optional_allocator_error", ""},
	{"bounds_check", ""},
	{"no_bounds_check", ""},
	{"type_assert", ""},
	{"no_type_assert", ""},
}

@(private)
offer_directives :: proc(c: ^Completer) {
	trace.zone("completion: offer directives")
	hash := len(c.lexemes) - 1
	if is_above_package(c) {
		for tag, i in documentation.words_of(.File_Tag) {
			offer(c, {label = strings.concatenate({"+", tag.name}), kind = .Keyword, order = i32(i)})
		}
		return
	}
	if is_in_asm_header(c) {
		add_directives(c, ASM_DIRECTIVES, asm_directives_given(c))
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
		add_unrolls(c, given[:])
	case .Definition:
		add_directives(c, EXPRESSIONS, given[:])
		add_directives(c, TYPES[1:])
	case .Expression, .Argument, .Literal, .Case:
		add_directives(c, EXPRESSIONS, given[:])
	case .Type:
		add_directives(c, TYPES, given[:])
		if innermost(c).bracket == .Block && kind_at(c, anchor) == .Colon {
			add_directives(c, LABELLED, given[:], len(TYPES))
			add_unrolls(c, given[:])
		}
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
is_in_asm_header :: proc(c: ^Completer) -> bool {
	level := innermost(c)
	if level.bracket != .Index || level.opening < 0 {
		return false
	}
	i := level.opening - 1
	for i >= 0 {
		lexeme := c.lexemes[i]
		#partial switch lexeme.kind {
		case .Asm:
			return true
		case .Close_Paren:
			if lexeme.partner <= 0 {
				return false
			}
			i = lexeme.partner - 1
			continue
		case .Semicolon, .Eq, .Colon, .Open_Brace, .Close_Brace:
			return false
		}
		i -= 1
	}
	return false
}

@(private = "file")
asm_directives_given :: proc(c: ^Completer) -> []string {
	names := make([dynamic]string, context.temp_allocator)
	opening := innermost(c).opening
	for i := max(opening, 0) + 1; i < len(c.lexemes) - 1; i += 1 {
		if c.lexemes[i].kind == .Hash && kind_at(c, i + 1) == .Ident {
			append(&names, text_of(c, c.lexemes[i + 1]))
		}
	}
	return names[:]
}

@(private = "file")
add_unrolls :: proc(c: ^Completer, given: []string) {
	if slice.contains(given, "unroll") {
		return
	}
	expands := c.ctx.client.capabilities.text_document.completion.completion_item.snippets && is_line_done(c)
	for unroll, i in UNROLLS {
		offer(c, {
			label   = unroll.name,
			filter  = "unroll",
			kind    = .Snippet if expands else .Keyword,
			insert  = unroll.call if expands else "unroll",
			snippet = expands,
			order   = i32(len(STATEMENTS) + i),
		})
		if !expands {
			return
		}
	}
}

@(private = "file")
add_directives :: proc(c: ^Completer, directives: []Directive, given: []string = nil, first := 0) {
	expands := c.ctx.client.capabilities.text_document.completion.completion_item.snippets && !is_followed_by(c, "(")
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
			order   = i32(first + i),
		})
	}
}
