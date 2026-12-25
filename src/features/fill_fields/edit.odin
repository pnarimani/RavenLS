package fill_fields

import "../../format"
import "../../refactor"
import "../../sema"
import "../../syntax"
import "core:strings"

@(private = "file")
Layout :: enum {
	One_Line,
	Opening_Lines,
	Before_Closing_Line,
	Before_Closing_Brace,
}

@(private)
plan_fill :: proc(plan: ^refactor.Plan, target: Target) {
	target := target
	code := target.file.text
	open, close := target.literal.open.offset, target.literal.close.offset
	count := len(target.literal.elems)
	last := syntax.last_offset(target.literal.elems[count - 1]) if count > 0 else open + 1
	has_comma := count == 0 || has_comma_between(code, last, close)

	written_end := close
	for written_end > open + 1 && is_blank(code[written_end - 1]) {
		written_end -= 1
	}
	layout := layout_of(target)
	start, end := written_end, written_end
	#partial switch layout {
	case .Opening_Lines:
		end = close
	case .Before_Closing_Line:
		start = line_start(code, close)
		end = start
	}

	needs_comma := !has_comma
	if needs_comma && last < start {
		refactor.replace(plan, target.file, last, last, ",")
		needs_comma = false
	}

	newline := syntax.newline_of(target.file)
	indent := item_indent(target) if layout != .One_Line else ""
	text := refactor.begin_text(plan, target.file, start, end)
	for field, i in target.missing {
		switch layout {
		case .One_Line, .Before_Closing_Brace:
			separator := "," if !has_comma && (i > 0 || needs_comma) else ""
			refactor.write(&text, separator, " " if layout == .One_Line else newline, indent)
			write_field(&text, &target, field)
			refactor.write(&text, "," if has_comma else "")
		case .Opening_Lines:
			refactor.write(&text, newline, indent)
			write_field(&text, &target, field)
			refactor.write(&text, ",")
		case .Before_Closing_Line:
			refactor.write(&text, indent)
			write_field(&text, &target, field)
			refactor.write(&text, ",", newline)
		}
	}
	if layout == .Opening_Lines {
		refactor.write(&text, newline, indentation_of(code, open))
	}
	refactor.finish_text(&text)
}

@(private = "file")
layout_of :: proc(target: Target) -> Layout {
	code := target.file.text
	open, close := target.literal.open.offset, target.literal.close.offset
	switch {
	case !strings.contains_rune(code[open:close], '\n'):
		return .One_Line if len(target.literal.elems) > 0 else .Opening_Lines
	case strings.trim_left(code[line_start(code, close):close], " \t") == "":
		return .Before_Closing_Line
	}
	return .Before_Closing_Brace
}

@(private = "file")
item_indent :: proc(target: Target) -> string {
	code := target.file.text
	#reverse for element in target.literal.elems {
		first := syntax.first_offset(element)
		if strings.trim_left(code[line_start(code, first):first], " \t") == "" {
			return code[line_start(code, first):first]
		}
	}
	outer := indentation_of(code, target.literal.open.offset)
	return strings.concatenate({outer, indent_unit(code, outer)})
}

@(private = "file")
indent_unit :: proc(code, outer: string) -> string {
	if strings.has_prefix(outer, "\t") {
		return "\t"
	}
	spaces := format.space_unit(code)
	return strings.repeat(" ", spaces) if spaces > 0 else "\t"
}

@(private = "file")
has_comma_between :: proc(code: string, start, end: int) -> bool {
	depth := 0
	for i := start; i < end; i += 1 {
		pair := code[i:min(i + 2, end)]
		switch {
		case pair == "/*":
			depth += 1
			i += 1
		case pair == "*/":
			depth -= 1
			i += 1
		case depth > 0:
		case pair == "//":
			for i < end && code[i] != '\n' {
				i += 1
			}
		case code[i] == ',':
			return true
		}
	}
	return false
}

@(private = "file")
line_start :: proc(code: string, offset: int) -> int {
	return strings.last_index_byte(code[:offset], '\n') + 1
}

@(private = "file")
indentation_of :: proc(code: string, offset: int) -> string {
	line := code[line_start(code, offset):]
	return line[:len(line) - len(strings.trim_left(line, " \t"))]
}

@(private = "file")
write_field :: proc(text: ^refactor.Text, target: ^Target, field: ^sema.Symbol) {
	write_name(text, target, field)
	zero := zero_of(target, field)
	refactor.write(text, " = ", zero.text)
	if zero.member != nil {
		write_name(text, target, zero.member)
	}
}

@(private = "file")
write_name :: proc(text: ^refactor.Text, target: ^Target, symbol: ^sema.Symbol) {
	if declared, is_declared := sema.target_of(target.session, symbol); is_declared {
		refactor.refer(text, symbol.name, declared)
	} else {
		refactor.write(text, symbol.name)
	}
}

@(private = "file")
is_blank :: proc(character: byte) -> bool {
	return character == ' ' || character == '\t' || character == '\r' || character == '\n'
}
