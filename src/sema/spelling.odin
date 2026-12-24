package sema

import "../syntax"
import "core:odin/ast"
import "core:strings"

Spelled :: struct {
	text:        string,
	names:       []Spelled_Name,
	is_writable: bool,
}

Spelled_Name :: struct {
	start, end: int,
	symbol:     ^Symbol,
}

@(private)
Spelling :: struct {
	file:       ^Package_File,
	scope:      ^Scope,
	offset:     int,
	is_short:   bool,
	is_writable: bool,
	names:      [dynamic]Spelled_Name,
}

spell_type :: proc(reading: Reading, offset: int, type: ^Type, is_short := false, allocator := context.allocator) -> Spelled {
	c := reading.c
	path := syntax.path_at(reading.file, offset, context.temp_allocator, bodies_of(reading.in_program.package_))
	spelling := Spelling {
		file        = reading.in_program,
		scope       = scope_of_path(reading.in_program, path),
		offset      = offset,
		is_short    = is_short,
		is_writable = true,
		names       = make([dynamic]Spelled_Name, allocator),
	}
	outer := c.spelling
	c.spelling = &spelling
	defer c.spelling = outer
	builder := strings.builder_make(allocator)
	write_type(c, &builder, type)
	return {strings.to_string(builder), spelling.names[:], spelling.is_writable && !is_short}
}

@(private)
spell_alias :: proc(c: ^Program, b: ^strings.Builder, alias: ^Symbol) {
	spell_name(c, b, alias, nil)
}

@(private)
spell_name :: proc(c: ^Program, b: ^strings.Builder, symbol: ^Symbol, type: ^Type) {
	spelling := c.spelling
	found := find_name(c, spelling.scope, symbol.name, spelling.offset)
	if found == nil || !names_type(c, found, symbol, type) {
		if qualifier, member := qualifier_of(c, symbol, type); qualifier != "" {
			strings.write_string(b, qualifier)
			strings.write_byte(b, '.')
			add_name(spelling, b, member)
			return
		}
		spelling.is_writable = false
		if package_ := symbol.package_; package_ != nil && package_ != spelling.file.package_ && package_ != runtime_package(c) && len(package_.files) > 0 {
			strings.write_string(b, package_.files[0].table.name)
			strings.write_byte(b, '.')
		}
	}
	add_name(spelling, b, symbol)
}

@(private)
spell_builtin :: proc(c: ^Program, name: string) {
	if found := find_name(c, c.spelling.scope, name, c.spelling.offset); found == nil || found.node != nil || strings.has_prefix(name, "untyped") {
		c.spelling.is_writable = false
	}
}

@(private)
spell_generic :: proc(c: ^Program, b: ^strings.Builder, name: string) {
	found := find_name(c, c.spelling.scope, name, c.spelling.offset)
	if found == nil || .Polymorphic not_in found.flags {
		c.spelling.is_writable = false
	}
	strings.write_string(b, name)
}

@(private = "file")
add_name :: proc(spelling: ^Spelling, b: ^strings.Builder, symbol: ^Symbol) {
	start := strings.builder_len(b^)
	strings.write_string(b, symbol.name)
	append(&spelling.names, Spelled_Name{start, strings.builder_len(b^), symbol})
}

@(private = "file")
names_type :: proc(c: ^Program, found, symbol: ^Symbol, type: ^Type) -> bool {
	if found == symbol {
		return true
	}
	if found.kind != .Type || symbol.alias != nil {
		return false
	}
	named := type_of_symbol(c, found)
	return named != nil && type != nil && are_identical(c, named, type)
}

@(private = "file")
qualifier_of :: proc(c: ^Program, symbol: ^Symbol, type: ^Type) -> (qualifier: string, member: ^Symbol) {
	spelling := c.spelling
	for declaration, i in spelling.file.table.all {
		if _, is_import := declaration.node.derived.(^ast.Import_Decl); !is_import || declaration.name == "_" {
			continue
		}
		imported := symbol_of_declaration(c, spelling.file, i)
		resolve_symbol(c, imported)
		if imported.imported == nil || find_name(c, spelling.scope, imported.name, spelling.offset) != imported {
			continue
		}
		candidate := find_package_symbol(c, imported.imported, symbol.name)
		if candidate != nil && candidate.visibility == .Public && names_type(c, candidate, symbol, type) {
			if imported.imported == symbol.package_ {
				return imported.name, candidate
			}
			if qualifier == "" {
				qualifier, member = imported.name, candidate
			}
		}
	}
	return
}
