package index

import "core:strings"

@(private = "file")
PREDECLARED_TYPES :: [?]string {
	"any", "bool", "b8", "b16", "b32", "b64", "byte", "rune", "string", "cstring", "string16", "cstring16", "rawptr", "typeid", "uintptr",
	"int", "i8", "i16", "i32", "i64", "i128", "uint", "u8", "u16", "u32", "u64", "u128",
	"i16le", "i32le", "i64le", "i128le", "u16le", "u32le", "u64le", "u128le",
	"i16be", "i32be", "i64be", "i128be", "u16be", "u32be", "u64be", "u128be",
	"f16", "f32", "f64", "f16le", "f32le", "f64le", "f16be", "f32be", "f64be",
	"complex32", "complex64", "complex128", "quaternion64", "quaternion128", "quaternion256", "Maybe",
}

@(private)
Names :: bit_set[0 ..< len(PREDECLARED_TYPES);u64]

@(private)
CERTAINLY_PREDECLARED :: `"".`

@(private)
is_predeclared :: proc(name: string) -> bool {
	_, is_known := number_of_predeclared(name)
	return is_known
}

@(private)
number_of_predeclared :: proc(name: string) -> (number: int, ok: bool) {
	if len(name) < 2 || len(name) > len("quaternion256") {
		return
	}
	@(static, rodata) types := PREDECLARED_TYPES
	for predeclared, i in types {
		if name == predeclared {
			return i, true
		}
	}
	return
}

@(private)
settle_types :: proc(drafts: []Draft) {
	context.allocator = context.temp_allocator
	redeclared := make(map[string]Names)
	for draft in drafts {
		if names := draft.redeclared + draft.known_in_package; names != {} {
			redeclared[draft.place.directory] = redeclared[draft.place.directory] + names
		}
	}
	for draft in drafts {
		names := redeclared[draft.place.directory] if len(redeclared) > 0 else {}
		for &declaration in draft.declarations {
			declaration.type = settle_type(declaration.type, names, draft.place.directory)
		}
		for &promotion in draft.promotions {
			promotion.type = settle_type(promotion.type, names, draft.place.directory)
		}
		for &link in draft.links {
			if link.type != "" {
				link.key = hash_text(settle_type(link.type, names, draft.place.directory))
				link.type = ""
			}
		}
	}
}

@(private = "file")
settle_type :: proc(type: string, redeclared: Names, directory: string) -> string {
	if redeclared == {} && !strings.contains(type, CERTAINLY_PREDECLARED) {
		return type
	}
	settled := strings.builder_make()
	for rest := type; rest != ""; {
		length := length_of_name(rest)
		name := rest[:length]
		switch {
		case length == 0:
			length = 1
			strings.write_byte(&settled, rest[0])
		case strings.has_prefix(name, CERTAINLY_PREDECLARED):
			strings.write_string(&settled, name[len(CERTAINLY_PREDECLARED):])
		case:
			number, is_known := number_of_predeclared(name)
			if is_known && number in redeclared {
				write_named_type(&settled, directory, name)
			} else {
				strings.write_string(&settled, name)
			}
		}
		rest = rest[length:]
	}
	return strings.to_string(settled)
}
