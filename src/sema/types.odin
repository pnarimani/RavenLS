package sema

import "core:odin/ast"

Basic_Kind :: enum u8 {
	Invalid,
	Bool,
	B8,
	B16,
	B32,
	B64,
	I8,
	U8,
	I16,
	U16,
	I32,
	U32,
	I64,
	U64,
	I128,
	U128,
	Rune,
	F16,
	F32,
	F64,
	Complex32,
	Complex64,
	Complex128,
	Quaternion64,
	Quaternion128,
	Quaternion256,
	Int,
	Uint,
	Uintptr,
	Rawptr,
	String,
	Cstring,
	String16,
	Cstring16,
	Any,
	Typeid,
	I16le,
	U16le,
	I32le,
	U32le,
	I64le,
	U64le,
	I128le,
	U128le,
	I16be,
	U16be,
	I32be,
	U32be,
	I64be,
	U64be,
	I128be,
	U128be,
	F16le,
	F32le,
	F64le,
	F16be,
	F32be,
	F64be,
	Untyped_Bool,
	Untyped_Integer,
	Untyped_Float,
	Untyped_Complex,
	Untyped_Quaternion,
	Untyped_String,
	Untyped_Rune,
	Untyped_Nil,
	Untyped_Uninit,
}

Family :: enum u8 {
	Boolean,
	Integer,
	Unsigned,
	Rune,
	Float,
	Complex,
	Quaternion,
	String,
	Pointer,
	Untyped,
	Little_Endian,
	Big_Endian,
}

Families :: bit_set[Family;u16]

NUMERIC :: Families{.Integer, .Rune, .Float, .Complex, .Quaternion}
ORDERED :: Families{.Integer, .Rune, .Float, .String, .Pointer}

Basic :: struct {
	kind:     Basic_Kind,
	name:     string,
	size:     int,
	families: Families,
}

Named :: struct {
	symbol:    ^Symbol,
	origin:    ^Symbol,
	base:      ^Type,
	arguments: []Type_Argument,
}

Type_Argument :: struct {
	name:  string,
	type:  ^Type,
	value: Value,
}

Pointer :: struct {
	element: ^Type,
}

Multi_Pointer :: struct {
	element: ^Type,
}

Soa_Pointer :: struct {
	element: ^Type,
}

Array :: struct {
	element:       ^Type,
	count:         i64,
	generic_count: ^Type,
	is_simd:       bool,
}

Enumerated_Array :: struct {
	element:   ^Type,
	index:     ^Type,
	is_sparse: bool,
}

Slice :: struct {
	element: ^Type,
}

Dynamic_Array :: struct {
	element: ^Type,
}

Fixed_Dynamic_Array :: struct {
	element:          ^Type,
	capacity:         i64,
	generic_capacity: ^Type,
}

Soa_Kind :: enum u8 {
	Fixed,
	Slice,
	Dynamic,
	Fixed_Dynamic,
}

Soa :: struct {
	kind:          Soa_Kind,
	element:       ^Type,
	count:         i64,
	generic_count: ^Type,
	owner:         ^Package,
	fields:        []^Symbol,
	has_fields:    bool,
}

Map :: struct {
	key, value: ^Type,
}

Struct :: struct {
	node:         ^ast.Struct_Type,
	scope:        ^Scope,
	fields:       []^Symbol,
	is_raw_union: bool,
	is_packed:    bool,
	is_generic:   bool,
}

Union :: struct {
	node:       ^ast.Union_Type,
	scope:      ^Scope,
	variants:   []^Type,
	has_lookup: bool,
	kind:       ast.Union_Type_Kind,
	is_generic: bool,
}

Enum :: struct {
	node:   ^ast.Enum_Type,
	base:   ^Type,
	values: []^Symbol,
}

Bit_Set :: struct {
	element:      ^Type,
	underlying:   ^Type,
	lower, upper: i64,
	is_range:     bool,
}

Bit_Field :: struct {
	node:    ^ast.Bit_Field_Type,
	backing: ^Type,
	fields:  []^Symbol,
}

Matrix :: struct {
	element:         ^Type,
	rows, columns:   i64,
	generic_rows:    ^Type,
	generic_columns: ^Type,
	is_row_major:    bool,
}

Procedure :: struct {
	node:             ^ast.Proc_Type,
	scope:            ^Scope,
	parameters:       []^Symbol,
	results:          []^Symbol,
	convention:       string,
	tags:             ast.Proc_Tags,
	is_generic:       bool,
	is_variadic:      bool,
	is_c_variadic:    bool,
	is_diverging:     bool,
	result_types:     []^Type,
	has_result_types: bool,
}

Tuple :: struct {
	types: []^Type,
}

Generic :: struct {
	name:           string,
	symbol:         ^Symbol,
	specialization: ^Type,
}

Type_Variant :: union {
	Basic,
	Named,
	Pointer,
	Multi_Pointer,
	Soa_Pointer,
	Array,
	Enumerated_Array,
	Slice,
	Dynamic_Array,
	Fixed_Dynamic_Array,
	Soa,
	Map,
	Struct,
	Union,
	Enum,
	Bit_Set,
	Bit_Field,
	Matrix,
	Procedure,
	Tuple,
	Generic,
}

Type :: struct {
	variant:   Type_Variant,
	canonical: ^Type,
	alias:     ^Symbol,
}
