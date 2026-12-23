package sema

import "../syntax"
import "core:odin/ast"

Symbol_Kind :: enum u8 {
	Invalid,
	Constant,
	Variable,
	Parameter,
	Field,
	Type,
	Procedure,
	Group,
	Builtin,
	Import,
	Library,
	Nil,
	Label,
	Asm,
}

Symbol_Flag :: enum u8 {
	Using,
	Subtype,
	Variadic,
	Any_Int,
	By_Pointer,
	Polymorphic,
	Has_Default,
	Result,
	Enum_Value,
	Private,
	Static_Name,
	Addressable,
	C_Variadic,
	No_Broadcast,
}

Symbol_Flags :: bit_set[Symbol_Flag;u16]

Symbol_State :: enum u8 {
	Unresolved,
	Resolving,
	Resolved,
}

Symbol :: struct {
	name:          string,
	kind:          Symbol_Kind,
	state:         Symbol_State,
	flags:         Symbol_Flags,
	visibility:    Visibility,
	builtin:       Builtin,
	file:          ^syntax.File,
	ident:         ^ast.Node,
	node:          ^ast.Node,
	index:         int,
	visible_from:  int,
	scope:         ^Scope,
	package_:      ^Package,
	foreign_block: ^ast.Foreign_Block_Decl,
	imported:      ^Package,
	type:          ^Type,
	value:         Value,
	alias:         ^Symbol,
	generic:       ^Symbol,
	previous:      ^Symbol,
}

Compound :: struct {
	node:  ^ast.Expr,
	scope: ^Scope,
}

Value :: union {
	bool,
	i128,
	f64,
	string,
	^Type,
	^Compound,
}

Mode :: enum u8 {
	Invalid,
	No_Value,
	Type,
	Constant,
	Value,
	Variable,
	Builtin,
	Group,
	Import,
	Optional_Ok,
	Label,
}

Operand :: struct {
	mode:   Mode,
	type:   ^Type,
	value:  Value,
	symbol: ^Symbol,
}

@(private)
INVALID :: Operand{}

@(private)
Finding :: struct {
	type:     ^Type,
	symbol:   ^Symbol,
	expected: ^Type,
	value:    ^Value,
	mode:     Mode,
}
