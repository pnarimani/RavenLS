package completion

import "../../lsp"
import "../../sema"
import "core:fmt"
import "core:strings"

@(private)
write_insertion :: proc(c: ^Completer, item: ^lsp.Completion_Item, candidate: ^Candidate, range: lsp.Range) {
	support := &c.ctx.client.capabilities.text_document.completion.completion_item
	text := candidate.insert if candidate.insert != "" else candidate.label
	is_call := false
	if candidate.snippet {
		item.insert_text_format = .Snippet
	}
	if support.snippets && candidate.symbol != nil && is_callable(candidate.symbol) && takes_call(c, candidate) {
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
is_callable :: proc(symbol: ^sema.Symbol) -> bool {
	return symbol.kind == .Procedure || symbol.kind == .Group || symbol.kind == .Builtin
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
	return !strings.has_prefix(strings.trim_left(c.text[c.end:], " \t"), "(")
}

@(private = "file")
call_snippet :: proc(c: ^Completer, candidate: ^Candidate) -> (snippet: string, has_stops: bool) {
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
	b := strings.builder_make()
	strings.write_byte(&b, '(')
	count := 0
	for parameter in parameters {
		if .Has_Default in parameter.flags || .Variadic in parameter.flags {
			continue
		}
		count += 1
		fmt.sbprintf(&b, "%s${{%d:%s}}", ", " if count > 1 else "", count, parameter.name)
	}
	if count == 0 {
		strings.write_string(&b, "$1")
	}
	strings.write_string(&b, ")$0")
	return strings.to_string(b), true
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
