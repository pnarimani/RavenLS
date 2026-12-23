package semantics

import "../../src/sema"
import export "core:odin/tool-format"
import "core:odin/ast"
import "core:strconv"
import "core:strings"

Accepted :: struct {
	reason:  string,
	aspects: bit_set[Aspect],
	applies: proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool,
}

ACCEPTED := []Accepted {
	{
		reason = "a field reached by `using` a value: the compiler reports the used variable, we the field",
		aspects = {.Declaration, .Kind},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return symbol != nil && symbol.kind == .Field && (entity.kind == .Variable || entity.kind == .Parameter) && symbol.name == entity.name
		},
	},
	{
		reason = "a named field in a literal: the compiler reports the `using` field that holds it",
		aspects = {.Declaration, .Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return symbol != nil && symbol.kind == .Field && entity.kind == .Field && symbol.name != entity.name
		},
	},
	{
		reason = "no type: the compiler exports none if instances of a generic procedure disagree or none exists",
		aspects = {.Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return entity.type < 0
		},
	},
	{
		reason = "the variable of a type switch: the compiler reports one per case, we the union at its declaration",
		aspects = {.Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			if symbol == nil || symbol.node == nil {
				return false
			}
			_, is_switch := symbol.node.derived.(^ast.Type_Switch_Stmt)
			return is_switch
		},
	},
	{
		reason = "a constant parameter like `$N`: the compiler calls it a type named `$N`, we a constant of its type",
		aspects = {.Kind, .Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return symbol != nil && symbol.kind == .Constant && .Polymorphic in symbol.flags && strings.has_prefix(theirs[.Type], "$")
		},
	},
	{
		reason = "inside a generic procedure: the compiler answers for one of its instances",
		aspects = {.Declaration, .Kind, .Type, .Value},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			is_open := symbol == nil || symbol.kind == .Group || strings.contains(ours[.Type], "$") || strings.contains(ours[.Type], "unknown") || ours[.Type] == "none" || ours[.Value] == "none"
			return is_in_generic && is_open
		},
	},
	{
		reason = "`c_va_list`: the library only documents it, the compiler defines it for each platform",
		aspects = {.Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return symbol != nil && (symbol.name == "c_va_list" || symbol.name == "va_list" || symbol.name == "va_list_arg")
		},
	},
	{
		reason = "constant text: the compiler shortens it and writes escapes twice",
		aspects = {.Value},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			is_text := strings.has_prefix(ours[.Value], "\"") && strings.has_prefix(theirs[.Value], "\"")
			return is_text && (strings.contains(theirs[.Value], " chars..") || strings.contains(theirs[.Value], "\\"))
		},
	},
	{
		reason = "constant numbers: the compiler prints 17 decimals, sets as signed and quaternions in full",
		aspects = {.Value},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return is_same_but_for_precision(ours[.Value], theirs[.Value])
		},
	},
	{
		reason = "a constant of a compound type: the compiler writes it out, we quote its source",
		aspects = {.Value},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return strings.contains(ours[.Value], "{") && strings.contains(theirs[.Value], "{")
		},
	},
	{
		reason = "text only: how generic parameters, long structs, `using` and `-> !` are written",
		aspects = {.Type},
		applies = proc(symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> bool {
			return is_same_but_for_style(ours[.Type], theirs[.Type])
		},
	},
}

@(private)
find_reason :: proc(aspect: Aspect, symbol: ^sema.Symbol, entity: ^export.Entity, ours, theirs: [Aspect]string, is_in_generic: bool) -> (reason: string, is_accepted: bool) {
	for accepted in ACCEPTED {
		if aspect in accepted.aspects && accepted.applies(symbol, entity, ours, theirs, is_in_generic) {
			return accepted.reason, true
		}
	}
	return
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
is_same_but_for_precision :: proc(ours, theirs: string) -> bool {
	if whole, is_whole := strconv.parse_i128(ours); is_whole {
		signed, is_signed := strconv.parse_i128(theirs)
		return is_signed && signed < 0 && (whole == signed + 1 << 32 || whole == signed + 1 << 64) || strings.has_suffix(theirs, "+0i+0j+0k")
	}
	if ours == "NaN" {
		return strings.has_prefix(theirs, "0.0")
	}
	number, is_number := strconv.parse_f64(ours)
	numerator, _, denominator := strings.partition(theirs, "/")
	rounded, is_rounded := strconv.parse_f64(numerator)
	return is_number && is_rounded && (abs(number - rounded) < 1e-16 || denominator != "" && abs(number) < 1e-300)
}

@(private = "file")
is_same_but_for_style :: proc(ours, theirs: string) -> bool {
	given, _ := strings.remove_all(ours, " -> !")
	given, _ = strings.remove_all(given, "using ")
	a, b := without_specializations(given), without_specializations(theirs)
	for len(a) > 0 && len(b) > 0 {
		if a[0] == '$' && strings.has_prefix(b, "type") && !strings.has_prefix(b, "typeid") {
			a, b = after_name(a[1:]), b[len("type"):]
			continue
		}
		if a[0] == '$' && b[0] == '0' {
			a, b = after_name(a[1:]), b[1:]
			continue
		}
		if a[0] == '$' && strings.has_prefix(strings.trim_prefix(b, "$"), "intrinsics.") {
			a, b = after_name(a[1:]), after_call(b)
			continue
		}
		if a[0] == '$' || b[0] == '$' {
			a, b = strings.trim_prefix(a, "$"), strings.trim_prefix(b, "$")
			continue
		}
		if a[0] == '{' && b[0] == '{' && is_shortened(b) {
			a, b = after_braces(a), after_braces(b)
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
is_shortened :: proc(text: string) -> bool {
	end := strings.index_byte(text, '}')
	return end > 0 && strings.has_suffix(text[:end], "...")
}

@(private = "file")
after_call :: proc(text: string) -> string {
	return text[strings.index_byte(text, ')') + 1:]
}

@(private = "file")
after_braces :: proc(text: string) -> string {
	depth := 0
	for i in 0 ..< len(text) {
		switch text[i] {
		case '{':
			depth += 1
		case '}':
			depth -= 1
			if depth == 0 {
				return text[i + 1:]
			}
		}
	}
	return ""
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
