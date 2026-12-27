package completion

import "../../lsp"
import "../../sema"
import "core:strings"

@(private)
write_insertion :: proc(c: ^Completer, item: ^lsp.Completion_Item, candidate: ^Candidate, range: lsp.Range) {
	support := &c.ctx.client.capabilities.text_document.completion.completion_item
	text := candidate.insert if candidate.insert != "" else candidate.label
	is_call := false
	if candidate.snippet {
		item.insert_text_format = .Snippet
	}
	if support.snippets && is_callable(candidate) && takes_call(c, candidate) {
		snippet, has_stops := call_snippet(c, candidate)
		text = strings.concatenate({text, snippet})
		is_call = true
		if has_stops {
			item.insert_text_format = .Snippet
		}
	}
	item.text_edit = lsp.Text_Edit{range, text}
	if support.commit_characters && !is_call && candidate.insert == "" {
		item.commit_characters = commit_characters_of(candidate.kind)
	}
}

@(private = "file")
is_callable :: proc(candidate: ^Candidate) -> bool {
	if candidate.declaration != nil {
		return candidate.kind == .Function
	}
	symbol := candidate.symbol
	return symbol != nil && (symbol.kind == .Procedure || symbol.kind == .Group || symbol.kind == .Builtin)
}

@(private = "file")
takes_call :: proc(c: ^Completer, candidate: ^Candidate) -> bool {
	#partial switch c.purpose {
	case .Definition, .Procedure_Name, .Type:
		return false
	}
	if candidate.insert != "" || is_procedure(c.expected) {
		return false
	}
	return !is_followed_by(c, "(")
}

@(private)
is_followed_by :: proc(c: ^Completer, code: string) -> bool {
	return strings.has_prefix(strings.trim_left(c.text[c.end:], " \t"), code)
}

@(private = "file")
call_snippet :: proc(c: ^Completer, candidate: ^Candidate) -> (snippet: string, has_stops: bool) {
	if candidate.declaration != nil {
		names, has_parameters := required_parameters(candidate.declaration.signature)
		return snippet_with(names) if has_parameters else "()", has_parameters
	}
	symbol := candidate.symbol
	base := sema.base_type(sema.type_of(c.session, symbol))
	if symbol.kind != .Procedure || base == nil {
		return "($1)$0", true
	}
	procedure, is_known := base.variant.(sema.Procedure)
	if !is_known {
		return "($1)$0", true
	}
	parameters := procedure.parameters
	if c.slot == .Method && candidate.kind == .Method && len(parameters) > 0 {
		parameters = parameters[1:]
	}
	if len(parameters) == 0 {
		return "()", false
	}
	required := make([dynamic]string, context.temp_allocator)
	for parameter in parameters {
		if .Has_Default not_in parameter.flags && .Variadic not_in parameter.flags {
			append(&required, parameter.name)
		}
	}
	return snippet_with(required[:]), true
}

@(private = "file")
snippet_with :: proc(names: []string) -> string {
	if len(names) == 0 {
		return "($1)$0"
	}
	b := strings.builder_make()
	strings.write_byte(&b, '(')
	for name, i in names {
		strings.write_string(&b, ", ${" if i > 0 else "${")
		strings.write_int(&b, i + 1)
		strings.write_byte(&b, ':')
		strings.write_string(&b, name)
		strings.write_byte(&b, '}')
	}
	strings.write_string(&b, ")$0")
	return strings.to_string(b)
}

@(private)
required_parameters :: proc(signature: string) -> (names: []string, has_parameters: bool) {
	names, has_parameters, _ = read_parameters(signature)
	return
}

@(private)
after_parameters :: proc(signature: string) -> (after: string, is_whole: bool) {
	_, _, end := read_parameters(signature)
	return signature[end:], end > 0 && !strings.has_suffix(signature, "...")
}

@(private = "file")
read_parameters :: proc(signature: string) -> (names: []string, has_parameters: bool, end: int) {
	open := strings.index_byte(signature, '(')
	if open < 0 {
		return nil, true, 0
	}
	found := make([dynamic]string, context.temp_allocator)
	untyped := 0
	depth := 0
	start := open + 1
	quote: u8
	scan: for i in open ..< len(signature) {
		if quote != 0 {
			if signature[i] == quote && (quote == '`' || !is_escaped(signature, i)) {
				quote = 0
			}
			continue
		}
		switch signature[i] {
		case '"', '\'', '`':
			quote = signature[i]
			continue
		case '(', '[', '{':
			depth += 1
		case ')', ']', '}':
			depth -= 1
		case ',':
		case:
			continue
		}
		if depth > 1 || depth == 1 && signature[i] != ',' {
			continue
		}
		part := strings.trim_space(signature[start:i])
		start = i + 1
		if part != "" {
			has_parameters = true
			name, colon, rest := strings.partition(part, ":")
			if last_word := strings.last_index_byte(name, ' '); last_word >= 0 {
				name = name[last_word + 1:]
			}
			append(&found, strings.trim_left(name, "$"))
			switch {
			case colon == "":
				untyped += 1
			case strings.contains_rune(rest, '=') || strings.has_prefix(strings.trim_space(rest), ".."):
				resize(&found, len(found) - 1 - untyped)
				untyped = 0
			case:
				untyped = 0
			}
		}
		if depth == 0 {
			end = i + 1
			break scan
		}
	}
	return found[:] if untyped == 0 else nil, has_parameters, end
}

@(private)
is_escaped :: proc(text: string, at: int) -> bool {
	backslashes := 0
	for backslashes < at && text[at - backslashes - 1] == '\\' {
		backslashes += 1
	}
	return backslashes % 2 == 1
}

@(private = "file")
commit_characters_of :: proc(kind: lsp.Completion_Item_Kind) -> []string {
	@(static, rodata)
	DOT := []string{"."}
	@(static, rodata)
	PARENTHESIS := []string{"("}
	#partial switch kind {
	case .Variable, .Field, .Module, .Enum, .Struct:
		return DOT
	case .Function, .Method:
		return PARENTHESIS
	}
	return nil
}
