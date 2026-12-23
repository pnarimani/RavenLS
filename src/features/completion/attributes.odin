package completion

import "../../syntax/parser"
import "core:odin/tokenizer"
import "core:slice"
import "core:strings"

@(private = "file")
Subject :: enum u8 {
	Procedure,
	Group,
	Variable,
	Local_Variable,
	Constant,
	Type,
	Foreign_Block,
	Foreign_Import,
	Import,
}

@(private = "file")
Subjects :: bit_set[Subject;u16]

@(private = "file")
Value :: enum u8 {
	None,
	Name,
	Text,
}

@(private = "file")
Attribute :: struct {
	name:     string,
	subjects: Subjects,
	value:    Value,
}

@(private = "file")
LINKED :: Subjects{.Procedure, .Variable}

@(private = "file")
EVERYTHING :: Subjects{.Procedure, .Group, .Variable, .Local_Variable, .Constant, .Type, .Foreign_Block, .Foreign_Import, .Import}

@(private = "file", rodata)
ATTRIBUTES := []Attribute {
	{"private", {.Procedure, .Group, .Variable, .Constant, .Type, .Foreign_Block}, .None},
	{"require_results", {.Procedure, .Group, .Foreign_Block}, .None},
	{"deprecated", {.Procedure, .Type}, .Text},
	{"test", {.Procedure}, .None},
	{"init", {.Procedure}, .None},
	{"fini", {.Procedure}, .None},
	{"export", LINKED + {.Foreign_Import}, .None},
	{"static", {.Variable, .Local_Variable}, .None},
	{"thread_local", {.Variable, .Local_Variable}, .None},
	{"rodata", {.Variable, .Local_Variable}, .None},
	{"require", LINKED + {.Foreign_Import, .Import}, .None},
	{"deferred_none", {.Procedure}, .Name},
	{"deferred_in", {.Procedure}, .Name},
	{"deferred_out", {.Procedure}, .Name},
	{"deferred_in_out", {.Procedure}, .Name},
	{"deferred_in_by_ptr", {.Procedure}, .Name},
	{"deferred_out_by_ptr", {.Procedure}, .Name},
	{"deferred_in_out_by_ptr", {.Procedure}, .Name},
	{"disabled", {.Procedure}, .Name},
	{"cold", {.Procedure}, .None},
	{"fast_math", {.Procedure}, .Name},
	{"optimization_mode", {.Procedure}, .Text},
	{"linkage", LINKED, .Text},
	{"link_name", LINKED, .Text},
	{"link_prefix", LINKED + {.Foreign_Block}, .Text},
	{"link_suffix", LINKED + {.Foreign_Block}, .Text},
	{"link_section", LINKED, .Text},
	{"default_calling_convention", {.Foreign_Block}, .Text},
	{"extra_linker_flags", {.Foreign_Import}, .Text},
	{"ignore_duplicates", {.Foreign_Import}, .None},
	{"priority_index", {.Foreign_Import}, .Name},
	{"entry_point_only", {.Procedure}, .None},
	{"require_target_feature", {.Procedure}, .Text},
	{"enable_target_feature", {.Procedure}, .Text},
	{"no_instrumentation", {.Procedure}, .None},
	{"instrumentation_enter", {.Procedure}, .None},
	{"instrumentation_exit", {.Procedure}, .None},
	{"no_sanitize_address", {.Procedure}, .None},
	{"no_sanitize_memory", {.Procedure}, .None},
	{"no_sanitize_thread", {.Procedure}, .None},
	{"futex", {.Procedure}, .None},
	{"futex_parameter", {.Procedure}, .Name},
	{"synchronizes", {.Procedure}, .None},
	{"synchronizes_shared", {.Procedure}, .None},
	{"objc_type", {.Procedure, .Group}, .Name},
	{"objc_name", {.Procedure, .Group}, .Text},
	{"objc_is_class_method", {.Procedure, .Group}, .Name},
	{"objc_selector", {.Procedure}, .Text},
	{"objc_implement", {.Procedure, .Type}, .None},
	{"objc_class", {.Type}, .Text},
	{"objc_superclass", {.Type}, .Name},
	{"objc_ivar", {.Type}, .Name},
	{"objc_context_provider", {.Type}, .Name},
	{"raddbg_type_view", {.Type}, .None},
	{"tag", EVERYTHING, .Text},
}

@(private)
offer_attributes :: proc(c: ^Completer) {
	subjects := subjects_below(c)
	given := given_attributes(c)
	expands := c.ctx.client.capabilities.text_document.completion.completion_item.snippets
	is_alone := kind_at(c, len(c.lexemes) - 1) == .At
	for attribute, i in ATTRIBUTES {
		if attribute.subjects & subjects == {} || slice.contains(given, attribute.name) {
			continue
		}
		insert := attribute.name
		switch attribute.value {
		case .None:
		case .Name:
			insert = strings.concatenate({insert, "=$1" if expands else "="})
		case .Text:
			insert = strings.concatenate({insert, "=\"$1\"" if expands else "="})
		}
		if is_alone {
			insert = strings.concatenate({"(", insert, ")"})
		}
		offer(c, {label = attribute.name, kind = .Property, insert = insert, snippet = expands && attribute.value != .None, order = i32(i)})
	}
}

@(private = "file")
given_attributes :: proc(c: ^Completer) -> []string {
	names := make([dynamic]string, context.temp_allocator)
	#reverse for lexeme, i in c.lexemes {
		if lexeme.kind == .At {
			break
		}
		if before := kind_at(c, i - 1); lexeme.kind == .Ident && (before == .Open_Paren || before == .Comma) {
			append(&names, text_of(c, lexeme))
		}
	}
	return names[:]
}

@(private = "file")
Reader :: struct {
	scanner: parser.Tokenizer,
	token:   tokenizer.Token,
}

@(private = "file")
advance :: proc(r: ^Reader) {
	for {
		r.token = parser.scan(&r.scanner)
		if r.token.kind != .Comment {
			return
		}
	}
}

@(private = "file")
skip_parentheses :: proc(r: ^Reader) {
	depth := 0
	for r.token.kind != .EOF {
		#partial switch r.token.kind {
		case .Open_Paren:
			depth += 1
		case .Close_Paren:
			depth -= 1
		}
		advance(r)
		if depth <= 0 {
			return
		}
	}
}

@(private = "file")
subjects_below :: proc(c: ^Completer) -> Subjects {
	is_local := false
	for level in c.levels {
		is_local ||= level.bracket == .Block && level.owner == .Proc
	}
	found := subjects_in(c.text[c.end:])
	if is_local {
		if .Variable in found {
			found += {.Local_Variable}
		}
		found &= {.Local_Variable}
	} else {
		found -= {.Local_Variable} if found != EVERYTHING else {}
	}
	return found
}

@(private = "file")
subjects_in :: proc(text: string) -> Subjects {
	r: Reader
	parser.init_tokenizer(&r.scanner, text, "", nil)
	advance(&r)
	for r.token.kind == .Comma || r.token.kind == .Close_Paren || r.token.kind == .Eq || r.token.kind == .String {
		advance(&r)
	}
	for r.token.kind == .At {
		advance(&r)
		if r.token.kind == .Open_Paren {
			skip_parentheses(&r)
		} else {
			advance(&r)
		}
	}
	#partial switch r.token.kind {
	case .Import:
		return {.Import}
	case .Foreign:
		advance(&r)
		return {.Foreign_Import} if r.token.kind == .Import else {.Foreign_Block}
	case .Ident:
		advance(&r)
		for r.token.kind == .Comma {
			advance(&r)
			advance(&r)
		}
		if r.token.kind != .Colon {
			return EVERYTHING
		}
		advance(&r)
		if r.token.kind != .Colon {
			return {.Variable}
		}
		advance(&r)
		return subjects_of_value(&r)
	}
	return EVERYTHING
}

@(private = "file")
subjects_of_value :: proc(r: ^Reader) -> Subjects {
	for r.token.kind == .Hash {
		advance(r)
		advance(r)
	}
	#partial switch r.token.kind {
	case .Proc:
		advance(r)
		return {.Group} if r.token.kind == .Open_Brace else {.Procedure}
	case .Struct, .Union, .Enum, .Bit_Field, .Bit_Set, .Distinct, .Map, .Matrix, .Pointer, .Open_Bracket:
		return {.Type}
	}
	return {.Constant}
}
