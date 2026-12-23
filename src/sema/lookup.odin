package sema

import "../workspace"
import "core:odin/ast"

@(private)
find_file_symbol :: proc(c: ^Program, file: ^Package_File, name: string) -> ^Symbol {
	first, is_known := file.table.by_name[name]
	if !is_known {
		return nil
	}
	for i := first; i != NO_DECLARATION; i = file.table.all[i].next {
		_, is_library := file.table.all[i].node.derived.(^ast.Foreign_Import_Decl)
		if (file.table.all[i].visibility == .File || is_library) && is_active(c, file, file.table.all[i].condition) {
			return symbol_of_declaration(c, file, i)
		}
	}
	return nil
}

@(private)
find_package_symbol :: proc(c: ^Program, package_: ^Package, name: string) -> ^Symbol {
	load_package(c, package_)
	if symbol, is_known := package_.names[name]; is_known {
		return symbol
	}
	is_builtin_documentation := package_ == c.intrinsics || package_ == c.builtin
	was_undecided := c.is_undecided
	c.is_undecided = false
	defer c.is_undecided ||= was_undecided
	found: ^Symbol
	search: for &file in package_.files {
		if !file.is_built && !is_builtin_documentation {
			continue
		}
		first, is_known := file.table.by_name[name]
		if !is_known {
			continue
		}
		for i := first; i != NO_DECLARATION; i = file.table.all[i].next {
			if file.table.all[i].visibility != .File && is_active(c, &file, file.table.all[i].condition) {
				found = symbol_of_declaration(c, &file, i)
				break search
			}
		}
	}
	if !c.is_aborted && !c.is_undecided {
		package_.names[clone_string(name, package_.allocator)] = found
	}
	return found
}

@(private)
is_active :: proc(c: ^Program, file: ^Package_File, condition: int) -> bool {
	if condition == NO_CONDITION {
		return true
	}
	activity := &file.conditions[condition]
	switch activity^ {
	case .Active:
		return true
	case .Inactive:
		return false
	case .Evaluating:
		c.is_undecided = true
		return false
	case .Unknown:
	}
	activity^ = .Evaluating
	evaluated := file.table.conditions[condition]
	is_met := is_active(c, file, evaluated.parent)
	if is_met {
		is_met = is_condition_met(c, file.scope, evaluated.statement.cond, evaluated.is_else)
	}
	activity^ = .Unknown if c.is_aborted else .Active if is_met else .Inactive
	return is_met
}

@(private)
is_condition_met :: proc(c: ^Program, scope: ^Scope, condition: ^ast.Expr, is_else: bool) -> bool {
	operand := check_expression(c, scope, condition)
	result, is_known := operand.value.(bool)
	return !is_known || result != is_else
}

@(private)
symbol_of_declaration :: proc(c: ^Program, file: ^Package_File, index: int) -> ^Symbol {
	if file.symbols[index] != nil {
		return file.symbols[index]
	}
	declaration := &file.table.all[index]
	symbol := new(Symbol, file.package_.allocator)
	symbol^ = {
		name          = declaration.name,
		ident         = declaration.ident,
		node          = declaration.node,
		index         = declaration.index,
		foreign_block = declaration.foreign_block,
		visibility    = declaration.visibility,
		file          = file.file,
		package_      = file.package_,
		scope         = file.scope,
	}
	file.symbols[index] = symbol
	#partial switch node in declaration.node.derived {
	case ^ast.Import_Decl:
		symbol.kind = .Import
		symbol.state = .Resolved
		if directory, is_resolved := workspace.resolve_import(c.settings, file.package_.directory, import_path(node), context.temp_allocator); is_resolved {
			symbol.imported = package_at(c, directory)
			depend_on(file.package_, symbol.imported)
		}
	case ^ast.Foreign_Import_Decl:
		symbol.kind = .Library
		symbol.state = .Resolved
	case ^ast.Value_Decl:
		symbol.kind = .Variable if node.is_mutable else .Constant
	}
	return symbol
}
