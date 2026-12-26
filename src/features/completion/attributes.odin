package completion

import "../../sema"
import "../../syntax/parser"
import "../../trace"
import "core:odin/tokenizer"
import "core:slice"
import "core:strings"

@(private = "file")
Subject :: enum u8 {
	Procedure,
	Foreign_Procedure,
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
EVERYTHING :: Subjects{.Procedure, .Foreign_Procedure, .Group, .Variable, .Local_Variable, .Constant, .Type, .Foreign_Block, .Foreign_Import, .Import}

@(private = "file")
ANY_VALUE :: Subjects{.Procedure, .Group, .Variable, .Constant, .Type}

@(private = "file", rodata)
ATTRIBUTES := []Attribute {
	{"private", {.Procedure, .Group, .Variable, .Constant, .Type, .Foreign_Block, .Foreign_Procedure}, .None},
	{"require_results", {.Procedure, .Group, .Foreign_Block}, .None},
	{"deprecated", {.Procedure, .Type}, .Text},
	{"test", {.Procedure}, .None},
	{"init", {.Procedure}, .None},
	{"fini", {.Procedure}, .None},
	{"export", LINKED + {.Foreign_Import}, .None},
	{"static", {.Local_Variable}, .None},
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
	{"futex", {.Procedure}, .Name},
	{"futex_parameter", {.Procedure}, .Name},
	{"synchronizes", {.Procedure}, .Name},
	{"synchronizes_shared", {.Procedure}, .Name},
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
	{"align", {.Variable, .Local_Variable}, .Name},
}

@(private = "file", rodata)
AT_FILE_SCOPE := []string{"private", "test", "init", "fini"}

@(private = "file")
Declaration :: struct {
	subjects:        Subjects,
	is_known:        bool,
	has_results:     bool,
	has_parameters:  bool,
	is_contextless:  bool,
	has_initializer: bool,
}

@(private)
offer_attributes :: proc(c: ^Completer) {
	trace.zone("completion: offer attributes")
	is_local := is_in_procedure(c)
	declaration := subjects_below(c, is_local)
	given := given_attributes(c)
	expands := c.ctx.client.capabilities.text_document.completion.completion_item.snippets
	is_alone := kind_at(c, len(c.lexemes) - 1) == .At && !is_followed_by(c, "(")
	has_value := is_assigned(c)
	for attribute, i in ATTRIBUTES {
		if !matches_subjects(attribute, declaration.subjects) || slice.contains(given, attribute.name) || is_local && slice.contains(AT_FILE_SCOPE, attribute.name) {
			continue
		}
		if !attribute_fits(attribute.name, declaration, given, is_local) {
			continue
		}
		insert := attribute.name
		value := attribute.value if !has_value else .None
		switch value {
		case .None:
		case .Name:
			insert = strings.concatenate({insert, "=$1" if expands else "="})
		case .Text:
			insert = strings.concatenate({insert, "=\"$1\"" if expands else "="})
		}
		if is_alone {
			insert = strings.concatenate({"(", insert, ")"})
		}
		offer(c, {label = attribute.name, kind = .Property, insert = insert, snippet = expands && value != .None, order = i32(i)})
	}
}

@(private = "file")
matches_subjects :: proc(attribute: Attribute, subjects: Subjects) -> bool {
	if attribute.subjects & subjects != {} {
		return true
	}
	if .Foreign_Procedure in subjects && .Procedure in attribute.subjects {
		if attribute.name == "export" || attribute.name == "no_instrumentation" {
			return false
		}
		return true
	}
	return false
}

@(private = "file")
attribute_fits :: proc(name: string, declaration: Declaration, given: []string, is_local: bool) -> bool {
	if declaration.is_known {
		is_procedure := .Procedure in declaration.subjects || .Foreign_Procedure in declaration.subjects
		if is_procedure || .Group in declaration.subjects {
			if name == "require_results" {
				return declaration.has_results
			}
			if name == "disabled" {
				return !declaration.has_results
			}
		}
		if is_procedure && (name == "init" || name == "fini") {
			return declaration.is_contextless && !declaration.has_parameters && !declaration.has_results
		}
	}
	switch name {
	case "test":
		return !slice.contains(given, "private")
	case "private":
		return !slice.contains(given, "test")
	case "rodata":
		if is_local && .Local_Variable in declaration.subjects {
			return slice.contains(given, "static")
		}
	case "static":
		return !slice.contains(given, "thread_local")
	case "thread_local":
		if slice.contains(given, "static") {
			return false
		}
		if !is_local && .Variable in declaration.subjects && declaration.has_initializer {
			return false
		}
	case "objc_implement":
		if .Type in declaration.subjects {
			return slice.contains(given, "objc_class")
		}
	}
	return true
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
	_ = skip_parentheses_content(r)
}

@(private = "file")
skip_parentheses_content :: proc(r: ^Reader) -> bool {
	depth := 0
	has_content := false
	for r.token.kind != .EOF {
		#partial switch r.token.kind {
		case .Open_Paren:
			depth += 1
		case .Close_Paren:
			depth -= 1
			if depth <= 0 {
				advance(r)
				return has_content
			}
		case .Semicolon, .Comma:
		case:
			if depth > 0 {
				has_content = true
			}
		}
		advance(r)
	}
	return has_content
}

@(private = "file")
is_in_procedure :: proc(c: ^Completer) -> bool {
	for level in c.levels {
		if level.bracket == .Block && level.owner == .Proc {
			return true
		}
	}
	return false
}

@(private = "file")
is_in_foreign_block :: proc(c: ^Completer) -> bool {
	for level in c.levels {
		if level.bracket == .Foreign {
			return true
		}
	}
	return false
}

@(private = "file")
subjects_below :: proc(c: ^Completer, is_local: bool) -> Declaration {
	declaration := inspect_declaration(c)
	if is_in_foreign_block(c) && .Procedure in declaration.subjects {
		declaration.subjects -= {.Procedure}
		declaration.subjects += {.Foreign_Procedure}
	}
	if is_local {
		if .Variable in declaration.subjects {
			declaration.subjects += {.Local_Variable}
		}
		declaration.subjects &= {.Local_Variable, .Procedure, .Foreign_Procedure, .Group, .Type, .Constant, .Foreign_Block}
	} else if declaration.subjects != EVERYTHING {
		declaration.subjects -= {.Local_Variable}
	}
	return declaration
}

@(private = "file")
inspect_declaration :: proc(c: ^Completer) -> Declaration {
	r: Reader
	parser.init_tokenizer(&r.scanner, c.text[c.end:], "", nil)
	r.scanner.flags = {.Insert_Semicolon}
	advance(&r)
	base := c.end
	for r.token.kind == .Comma || r.token.kind == .Close_Paren || r.token.kind == .Eq || r.token.kind == .String || r.token.kind == .Semicolon {
		advance(&r)
	}
	for r.token.kind == .At {
		advance(&r)
		if r.token.kind == .Open_Paren {
			skip_parentheses(&r)
		} else {
			advance(&r)
		}
		for r.token.kind == .Semicolon {
			advance(&r)
		}
	}
	#partial switch r.token.kind {
	case .Import:
		return {subjects = {.Import}, is_known = true}
	case .Foreign:
		advance(&r)
		return {subjects = {.Foreign_Import} if r.token.kind == .Import else {.Foreign_Block}, is_known = true}
	case .Ident:
		return declaration_after_name(c, &r, base)
	}
	return {subjects = EVERYTHING, is_known = false}
}

@(private = "file")
declaration_after_name :: proc(c: ^Completer, r: ^Reader, base: int) -> Declaration {
	name := base + r.token.pos.offset
	advance(r)
	for r.token.kind == .Comma {
		advance(r)
		for r.token.kind == .Semicolon {
			advance(r)
		}
		if r.token.kind == .Ident {
			advance(r)
		}
	}
	if r.token.kind != .Colon {
		return {subjects = EVERYTHING, is_known = false}
	}
	advance(r)
	if r.token.kind == .Colon {
		advance(r)
		return value_declaration(c, r, base, name)
	}
	if r.token.kind == .Eq {
		return {subjects = {.Variable}, is_known = true, has_initializer = true}
	}
	return typed_declaration(r)
}

@(private = "file")
typed_declaration :: proc(r: ^Reader) -> Declaration {
	depth := 0
	for r.token.kind != .EOF {
		#partial switch r.token.kind {
		case .Open_Paren, .Open_Bracket, .Open_Brace:
			depth += 1
		case .Close_Paren, .Close_Bracket, .Close_Brace:
			if depth > 0 {
				depth -= 1
			}
		case .Colon:
			if depth == 0 {
				return {subjects = {.Constant}, is_known = true}
			}
		case .Eq:
			if depth == 0 {
				return {subjects = {.Variable}, is_known = true, has_initializer = true}
			}
		case .Semicolon:
			if depth == 0 {
				return {subjects = {.Variable}, is_known = true}
			}
		}
		advance(r)
	}
	return {subjects = {.Variable}, is_known = true}
}

@(private = "file")
declared_value :: proc(c: ^Completer, name: int) -> (declaration: Declaration, ok: bool) {
	symbol := sema.symbol_at(c.session, c.ctx.file, name)
	if symbol == nil {
		return
	}
	type := sema.type_of(c.session, symbol)
	#partial switch symbol.kind {
	case .Type:
		return {subjects = {.Type}, is_known = true}, true
	case .Constant:
		if type != nil {
			return {subjects = {.Constant}, is_known = true}, true
		}
	}
	return
}

@(private = "file")
value_declaration :: proc(c: ^Completer, r: ^Reader, base, name: int) -> Declaration {
	if r.token.kind == .Semicolon || r.token.kind == .EOF {
		return {subjects = ANY_VALUE, is_known = false}
	}
	for r.token.kind == .Hash {
		advance(r)
		if r.token.kind == .Semicolon || r.token.kind == .EOF {
			break
		}
		if r.token.kind != .Open_Paren {
			advance(r)
		}
		if r.token.kind == .Open_Paren {
			skip_parentheses(r)
		}
	}
	if r.token.kind == .Semicolon || r.token.kind == .EOF {
		return {subjects = ANY_VALUE, is_known = false}
	}
	if r.token.kind != .Proc {
		if declaration, ok := declared_value(c, name); ok {
			return declaration
		}
		if ends_in_literal(r^) {
			return {subjects = {.Constant}, is_known = true}
		}
	}
	#partial switch r.token.kind {
	case .Proc:
		return procedure_declaration(c, r, base)
	case .Struct, .Union, .Enum, .Bit_Field, .Bit_Set, .Distinct, .Map, .Matrix, .Pointer, .Open_Bracket:
		return {subjects = {.Type}, is_known = true}
	case .Ident:
		return identifier_declaration(c, r, base)
	}
	return {subjects = {.Constant}, is_known = true}
}

@(private = "file")
identifier_declaration :: proc(c: ^Completer, r: ^Reader, base: int) -> Declaration {
	offset := base + r.token.pos.offset
	name := r.token.text
	advance(r)
	for r.token.kind == .Period {
		advance(r)
		if r.token.kind != .Ident {
			break
		}
		offset = base + r.token.pos.offset
		name = ""
		advance(r)
	}
	symbol := sema.symbol_at(c.session, c.ctx.file, offset)
	if symbol == nil && name != "" {
		symbol = symbol_in_reach(c, name)
	}
	#partial switch r.token.kind {
	case .Open_Paren:
		if symbol != nil && gives_a_value(symbol) {
			return {subjects = {.Constant}, is_known = true}
		}
		return {subjects = {.Type, .Constant}, is_known = true}
	}
	if symbol != nil {
		#partial switch symbol.kind {
		case .Type:
			return {subjects = {.Type}, is_known = true}
		case .Procedure, .Group:
			return {subjects = {}, is_known = true}
		case:
			return {subjects = {.Constant}, is_known = true}
		}
	}
	return {subjects = {.Type, .Constant}, is_known = true}
}

@(private = "file")
gives_a_value :: proc(symbol: ^sema.Symbol) -> bool {
	#partial switch symbol.kind {
	case .Type:
		return symbol.generic == nil
	case .Builtin:
		return symbol.name != "type_of"
	}
	return false
}

@(private = "file")
symbol_in_reach :: proc(c: ^Completer, name: string) -> ^sema.Symbol {
	for visible in sema.visible_names(c.session, c.ctx.file, c.start, context.temp_allocator) {
		if visible.symbol.name == name {
			sema.type_of(c.session, visible.symbol)
			return visible.symbol
		}
	}
	return nil
}

@(private = "file")
ends_in_literal :: proc(reader: Reader) -> bool {
	r := reader
	depth, braces, bodies := 0, 0, 0
	for r.token.kind != .EOF && !(depth == 0 && r.token.kind == .Semicolon) {
		#partial switch r.token.kind {
		case .Open_Brace:
			braces += int(depth == 0)
			depth += 1
		case .Open_Paren, .Open_Bracket:
			depth += 1
		case .Close_Brace, .Close_Paren, .Close_Bracket:
			depth -= 1
		case .Struct, .Union, .Enum, .Bit_Field:
			bodies += int(depth == 0)
		}
		advance(&r)
	}
	return braces > bodies
}

@(private = "file")
procedure_declaration :: proc(c: ^Completer, r: ^Reader, base: int) -> Declaration {
	advance(r)
	declaration := Declaration{subjects = {.Procedure}, is_known = true}
	if r.token.kind == .Open_Brace {
		declaration.subjects = {.Group}
		declaration.has_results = group_has_results(c, r, base)
		return declaration
	}
	if r.token.kind == .String {
		declaration.is_contextless = strings.trim(r.token.text, "\"`") == "contextless"
		advance(r)
	}
	if r.token.kind == .Open_Paren {
		declaration.has_parameters = skip_parentheses_content(r)
	}
	if r.token.kind == .Arrow_Right {
		advance(r)
		if r.token.kind == .Open_Paren {
			declaration.has_results = skip_parentheses_content(r)
		} else if r.token.kind != .EOF && r.token.kind != .Semicolon && r.token.kind != .Open_Brace && r.token.kind != .Not {
			declaration.has_results = true
		}
	}
	return declaration
}

@(private = "file")
group_has_results :: proc(c: ^Completer, r: ^Reader, base: int) -> bool {
	depth := 0
	has_results := false
	for r.token.kind != .EOF {
		#partial switch r.token.kind {
		case .Open_Brace:
			depth += 1
		case .Close_Brace:
			depth -= 1
			if depth <= 0 {
				advance(r)
				return has_results
			}
		case .Ident:
			if depth == 1 {
				if symbol := sema.symbol_at(c.session, c.ctx.file, base + r.token.pos.offset); symbol != nil {
					if type := sema.base_type(sema.type_of(c.session, symbol)); type != nil {
						if procedure, is_procedure := type.variant.(sema.Procedure); is_procedure && len(procedure.results) > 0 {
							has_results = true
						}
					}
				}
			}
		}
		advance(r)
	}
	return has_results
}
