package semantics

import "../../src/sema"
import export "core:odin/tool-format"
import "core:strings"

Accepted :: struct {
	reason:  string,
	aspects: bit_set[Aspect],
	applies: proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string) -> bool,
}

ACCEPTED := []Accepted {
	{
		reason = "the compiler reports a field reached by `using` a value as a variable at the place of that value, but the field is what an editor should show",
		aspects = {.Declaration, .Kind},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string) -> bool {
			return symbol != nil && symbol.kind == .Field && (entity.kind == .Variable || entity.kind == .Parameter) && symbol.name == entity.name
		},
	},
	{
		reason = "the compiler writes a type parameter as `type` or without its specialization, depending on where it is used, while we always write the same",
		aspects = {.Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string) -> bool {
			if !strings.contains(ours[.Type], "$") {
				return false
			}
			return without_specializations(ours[.Type]) == without_specializations(theirs[.Type]) || is_same_but_for_parameters(ours[.Type], theirs[.Type])
		},
	},
	{
		reason = "in a literal, the compiler reports the `using` field that holds the named one",
		aspects = {.Declaration, .Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string) -> bool {
			return symbol != nil && symbol.kind == .Field && entity.kind == .Field && symbol.name != entity.name
		},
	},
	{
		reason = "the compiler exports no type when the instances of a generic procedure disagree or no instance exists",
		aspects = {.Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string) -> bool {
			return entity.type < 0
		},
	},
	{
		reason = "the compiler gives procedures that it implements itself no type, while we show the documented one",
		aspects = {.Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string) -> bool {
			return entity.kind == .Builtin
		},
	},
}

@(private)
is_accepted_difference :: proc(aspect: Aspect, symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string) -> bool {
	for accepted in ACCEPTED {
		if aspect in accepted.aspects && accepted.applies(symbol, entity, ours, theirs) {
			return true
		}
	}
	return false
}

@(private = "file")
without_specializations :: proc(text: string) -> string {
	kept := strings.builder_make()
	depth := -1
	level := 0
	for i in 0 ..< len(text) {
		character := text[i]
		if depth < 0 && character == '/' {
			depth = level
		}
		switch character {
		case '(', '[', '{':
			level += 1
		case ')', ']', '}':
			level -= 1
			if level < depth {
				depth = -1
			}
		case ',':
			if level == depth {
				depth = -1
			}
		}
		if depth < 0 {
			strings.write_byte(&kept, character)
		}
	}
	return strings.to_string(kept)
}

@(private = "file")
is_same_but_for_parameters :: proc(ours, theirs: string) -> bool {
	a, b := without_specializations(ours), without_specializations(theirs)
	for len(a) > 0 && len(b) > 0 {
		if a[0] == '$' && strings.has_prefix(b, "type") && !strings.has_prefix(b, "typeid") {
			a, b = after_name(a[1:]), b[len("type"):]
			continue
		}
		if a[0] != b[0] {
			return false
		}
		a, b = a[1:], b[1:]
	}
	return len(a) == len(b)
}

@(private = "file")
after_name :: proc(text: string) -> string {
	for i in 0 ..< len(text) {
		switch text[i] {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
		case:
			return text[i:]
		}
	}
	return ""
}
