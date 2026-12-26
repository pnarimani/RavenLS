package index

import "../text"

Kind :: enum u8 {
	Procedure,
	Procedure_Group,
	Struct,
	Union,
	Enum,
	Bit_Set,
	Bit_Field,
	Type,
	Alias,
	Constant,
	Variable,
	Foreign_Library,
}

Flag :: enum u16 {
	Package_Private,
	File_Private,
	Builtin,
	Test,
	Deprecated,
	Foreign,
	Conditional,
	Generic,
	Distinct,
	Renames,
	Needs_Target_Feature,
	Constrained,
	Gated,
	Untaken,
	Restricted,
}

Flags :: bit_set[Flag;u16]

Package :: struct {
	name:            string,
	import_name:     string,
	import_path:     string,
	directory:       string,
	link:            string,
	is_in_workspace: bool,
	is_outside:      bool,
	is_for_target:   bool,
}

Declaration :: struct {
	name:       string,
	signature:  string,
	type:       string,
	kind:       Kind,
	flags:      Flags,
	pkg:        Package,
	path:       string,
	start, end: int,
	name_start: int,
	line:       u32,
	column:     [text.Encoding]u32,
}

name_range :: proc(declaration: Declaration, encoding: text.Encoding) -> text.Range {
	start := text.Position{declaration.line, declaration.column[encoding]}
	return {start, {start.line, start.character + text.length_in(declaration.name, encoding)}}
}
