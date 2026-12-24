package semantic_tokens

import "core:slice"

@(private)
Kind :: enum u8 {
	Namespace,
	Type,
	Struct,
	Enum,
	Type_Parameter,
	Parameter,
	Variable,
	Property,
	Enum_Member,
	Function,
	Macro,
	Decorator,
	Label,
}

@(private)
Modifier :: enum u8 {
	Declaration,
	Readonly,
	Static,
	Deprecated,
	Default_Library,
}

@(private)
Modifiers :: bit_set[Modifier;u8]

@(private = "file", rodata)
KIND_NAMES := [Kind]string {
	.Namespace      = "namespace",
	.Type           = "type",
	.Struct         = "struct",
	.Enum           = "enum",
	.Type_Parameter = "typeParameter",
	.Parameter      = "parameter",
	.Variable       = "variable",
	.Property       = "property",
	.Enum_Member    = "enumMember",
	.Function       = "function",
	.Macro          = "macro",
	.Decorator      = "decorator",
	.Label          = "label",
}

@(private = "file", rodata)
MODIFIER_NAMES := [Modifier]string {
	.Declaration     = "declaration",
	.Readonly        = "readonly",
	.Static          = "static",
	.Deprecated      = "deprecated",
	.Default_Library = "defaultLibrary",
}

@(private)
Legend :: struct {
	types:          []string,
	modifiers:      []string,
	type_of:        [Kind]int,
	modifier_bit:   [Modifier]u32,
}

@(private)
legend_for :: proc(understood_types, understood_modifiers: []string, allocator := context.allocator) -> (legend: Legend) {
	types := make([dynamic]string, allocator)
	for name, kind in KIND_NAMES {
		legend.type_of[kind] = -1
		if slice.contains(understood_types, name) {
			legend.type_of[kind] = len(types)
			append(&types, name)
		}
	}
	for kind in Kind {
		if legend.type_of[kind] < 0 && (kind == .Struct || kind == .Enum || kind == .Type_Parameter) {
			legend.type_of[kind] = legend.type_of[.Type]
		}
	}
	modifiers := make([dynamic]string, allocator)
	for name, modifier in MODIFIER_NAMES {
		if slice.contains(understood_modifiers, name) {
			legend.modifier_bit[modifier] = 1 << u32(len(modifiers))
			append(&modifiers, name)
		}
	}
	legend.types = types[:]
	legend.modifiers = modifiers[:]
	return
}
