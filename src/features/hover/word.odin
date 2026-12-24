package hover

import "../../documentation"
import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

@(private)
explain_word :: proc(sheet: ^Sheet, subject: ^Subject) -> bool {
	file := subject.ctx.file
	if explain_file_tag(sheet, subject) {
		return true
	}
	if syntax.is_in_comment(file, subject.offset) || is_in_literal(subject.path) {
		return false
	}
	start, end := word_around(file.text, subject.offset, "")
	word := file.text[start:end]
	if word == "" {
		return false
	}
	if start > 0 && file.text[start - 1] == '#' {
		return explain_as(sheet, .Directive, word, "#", "")
	}
	if is_name_of_attribute(subject.path, start) {
		return explain_as(sheet, .Attribute, word, "@(", ")")
	}
	if len(subject.path) > 0 {
		#partial switch node in subject.path[len(subject.path) - 1].derived {
		case ^ast.Ident:
			return false
		case ^ast.Implicit:
			type := sema.type_between(&subject.ctx.resolver, file, node.pos.offset, node.end.offset)
			return explain_as(sheet, .Keyword, word, "", strings.concatenate({": ", sema.shown_text_of_type(&subject.ctx.resolver, type)}))
		}
	}
	return explain_as(sheet, .Keyword, word, "", "")
}

@(private = "file")
explain_as :: proc(sheet: ^Sheet, kind: documentation.Word_Kind, word, before, after: string) -> bool {
	text := documentation.explanation_of(kind, word)
	if text == "" {
		return false
	}
	append(&sheet.code, strings.concatenate({before, word, after}))
	add_fact(sheet, "%s", text)
	return true
}

@(private = "file")
explain_file_tag :: proc(sheet: ^Sheet, subject: ^Subject) -> bool {
	text, offset := subject.ctx.file.text, subject.offset
	line_start := strings.last_index_byte(text[:offset], '\n') + 1
	if !strings.has_prefix(text[line_start:], "#+") {
		return false
	}
	start, end := word_around(text, offset, "-:")
	tag_start, tag_end := word_around(text, line_start + len("#+"), "-:")
	tag := text[tag_start:tag_end]
	if start == tag_start || offset < tag_start {
		return explain_as(sheet, .File_Tag, tag, "#+", "")
	}
	before := strings.concatenate({"#+", tag, " !" if text[start - 1] == '!' else " "})
	switch tag {
	case "feature":
		return explain_as(sheet, .Feature, text[start:end], before, "")
	case "vet":
		return explain_as(sheet, .Vet_Flag, text[start:end], before, "")
	case "analysis":
		return explain_as(sheet, .Analysis, text[start:end], before, "")
	}
	return false
}

@(private = "file")
is_in_literal :: proc(path: []^ast.Node) -> bool {
	if len(path) == 0 {
		return false
	}
	_, is_literal := path[len(path) - 1].derived.(^ast.Basic_Lit)
	return is_literal
}

@(private = "file")
is_name_of_attribute :: proc(path: []^ast.Node, offset: int) -> bool {
	#reverse for node in path {
		attribute := node.derived.(^ast.Attribute) or_continue
		for element in attribute.elems {
			if element.pos.offset == offset {
				return true
			}
		}
	}
	return false
}

@(private = "file")
word_around :: proc(text: string, offset: int, extra: string) -> (start, end: int) {
	is_part :: proc(letter: byte, extra: string) -> bool {
		switch letter {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
			return true
		}
		return strings.index_byte(extra, letter) >= 0
	}
	start, end = offset, offset
	for start > 0 && is_part(text[start - 1], extra) {
		start -= 1
	}
	for end < len(text) && is_part(text[end], extra) {
		end += 1
	}
	return
}
