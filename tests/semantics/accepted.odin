package semantics

import "../../src/sema"
import export "core:odin/tool-format"
import "core:odin/ast"
import "core:strconv"
import "core:strings"

Reason :: enum {
	Used_Field,
	Literal_Field,
	Switch_Variable,
	Constant_Parameter,
	Generic_Instance,
	Generic_Member,
	Argument_Value,
	Variadic_List,
	Shortened_Text,
	Number_Format,
	Compound_Constant,
	Type_Style,
	Generic_Alias,
}

Comparison :: struct {
	session:       ^sema.Session,
	symbol:        ^sema.Symbol,
	entity:        ^export.Entity,
	ours, theirs:  [Aspect]string,
	is_in_generic: bool,
}

Accepted :: struct {
	reason:  string,
	aspects: bit_set[Aspect],
	applies: proc(name: Comparison) -> bool,
}

ACCEPTED := [Reason]Accepted {
	.Used_Field = {
		reason = "a field reached by `using` a value: the compiler reports the used variable, we the field",
		aspects = {.Declaration, .Kind},
		applies = proc(name: Comparison) -> bool {
			return name.symbol != nil && name.symbol.kind == .Field && (name.entity.kind == .Variable || name.entity.kind == .Parameter) && name.symbol.name == name.entity.name
		},
	},
	.Literal_Field = {
		reason = "a named field in a literal: the compiler reports the `using` field that holds it",
		aspects = {.Declaration, .Type},
		applies = proc(name: Comparison) -> bool {
			return name.symbol != nil && name.symbol.kind == .Field && name.entity.kind == .Field && name.symbol.name != name.entity.name
		},
	},
	.Switch_Variable = {
		reason = "the variable of a type switch: the compiler reports one per case, we the union at its declaration",
		aspects = {.Type},
		applies = proc(name: Comparison) -> bool {
			return name.symbol != nil && is_variable_of_type_switch(name.symbol) && is_variant_of(name.session, name.theirs[.Type], sema.type_of(name.session, name.symbol))
		},
	},
	.Constant_Parameter = {
		reason = "a constant parameter like `$N`: the compiler calls it a type named `$N`, we a constant of its type",
		aspects = {.Kind, .Type},
		applies = proc(name: Comparison) -> bool {
			return name.symbol != nil && name.symbol.kind == .Constant && .Polymorphic in name.symbol.flags && strings.has_prefix(name.theirs[.Type], "$")
		},
	},
	.Generic_Instance = {
		reason = "inside a generic procedure: the compiler answers for one of its instances",
		aspects = {.Declaration, .Kind, .Type, .Value},
		applies = proc(name: Comparison) -> bool {
			return name.is_in_generic && name.symbol != nil && (name.symbol.kind == .Group || .Polymorphic in name.symbol.flags || strings.contains(name.ours[.Type], "$"))
		},
	},
	.Generic_Member = {
		reason = "a member of `$T` in a generic procedure, or a value made from one: only an instance has it",
		aspects = {.Declaration, .Kind, .Type, .Value},
		applies = proc(name: Comparison) -> bool {
			is_unknown_member := name.symbol == nil && name.entity.kind == .Field
			is_made_from_one := name.symbol != nil && name.symbol.kind == .Variable && (name.ours[.Type] == "none" || name.ours[.Type] == "unknown")
			return name.is_in_generic && (is_unknown_member || is_made_from_one)
		},
	},
	.Argument_Value = {
		reason = "the name of a constant argument: we know the value it has in this call",
		aspects = {.Value},
		applies = proc(name: Comparison) -> bool {
			return name.symbol != nil && .Polymorphic in name.symbol.flags && name.entity.kind == .Constant && name.theirs[.Value] == "none"
		},
	},
	.Variadic_List = {
		reason = "`c_va_list`: the library only documents it, the compiler defines it for each platform",
		aspects = {.Type},
		applies = proc(name: Comparison) -> bool {
			return name.symbol != nil && (name.symbol.name == "c_va_list" || name.symbol.name == "va_list" || name.symbol.name == "va_list_arg")
		},
	},
	.Shortened_Text = {
		reason = "constant text: the compiler shortens it and writes escapes twice",
		aspects = {.Value},
		applies = proc(name: Comparison) -> bool {
			is_text := strings.has_prefix(name.ours[.Value], "\"") && strings.has_prefix(name.theirs[.Value], "\"")
			return is_text && (strings.contains(name.theirs[.Value], " chars..") || strings.contains(name.theirs[.Value], "\\"))
		},
	},
	.Number_Format = {
		reason = "constant numbers: the compiler prints 17 decimals, sets as signed and quaternions in full",
		aspects = {.Value},
		applies = proc(name: Comparison) -> bool {
			return is_same_but_for_precision(name.ours[.Value], name.theirs[.Value])
		},
	},
	.Compound_Constant = {
		reason = "a constant of a compound type: the compiler writes it out, we quote its source",
		aspects = {.Value},
		applies = proc(name: Comparison) -> bool {
			return strings.contains(name.ours[.Value], "{") && strings.contains(name.theirs[.Value], "{")
		},
	},
	.Generic_Alias = {
		reason = "a use of an alias of a polymorphic type: the compiler reports the type itself, we the alias",
		aspects = {.Declaration},
		applies = proc(name: Comparison) -> bool {
			return name.symbol != nil && name.symbol.kind == .Type && name.symbol.alias != nil && name.symbol.generic != nil && name.symbol.generic != name.symbol
		},
	},
	.Type_Style = {
		reason = "text only: how generic parameters, long structs, `using` and `-> !` are written",
		aspects = {.Type},
		applies = proc(name: Comparison) -> bool {
			return is_same_but_for_style(name.ours[.Type], name.theirs[.Type])
		},
	},
}

@(private)
find_reason :: proc(aspect: Aspect, comparison: Comparison) -> (found: Reason, is_accepted: bool) {
	for accepted, reason in ACCEPTED {
		if aspect in accepted.aspects && accepted.applies(comparison) {
			return reason, true
		}
	}
	return
}

@(private = "file")
is_variable_of_type_switch :: proc(symbol: ^sema.Symbol) -> bool {
	if symbol.node == nil {
		return false
	}
	_, is_switch := symbol.node.derived.(^ast.Type_Switch_Stmt)
	return is_switch
}

@(private = "file")
is_variant_of :: proc(session: ^sema.Session, name: string, type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case sema.Basic:
		return variant.kind == .Any
	case sema.Union:
		for candidate in variant.variants {
			if sema.text_of_type(session, candidate) == name {
				return true
			}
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
