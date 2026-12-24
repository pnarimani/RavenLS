package fill_fields

import "../../refactor"
import "../../sema"

@(private)
plan_fill :: proc(plan: ^refactor.Plan, target: Target) {
	code := target.file.text
	literal := target.literal
	at := literal.close.offset
	for at > literal.open.offset + 1 && is_blank(code[at - 1]) {
		at -= 1
	}
	text := refactor.begin_text(plan, target.file, at, at)
	for field, i in target.missing {
		refactor.write(&text, "" if i == 0 && len(literal.elems) == 0 else ", ")
		write_field(&text, target, field)
	}
	refactor.finish_text(&text)
}

@(private = "file")
write_field :: proc(text: ^refactor.Text, target: Target, field: ^sema.Symbol) {
	write_name(text, target, field)
	zero := zero_of(target, field)
	refactor.write(text, " = ", zero.text)
	if zero.member != nil {
		write_name(text, target, zero.member)
	}
}

@(private = "file")
write_name :: proc(text: ^refactor.Text, target: Target, symbol: ^sema.Symbol) {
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
