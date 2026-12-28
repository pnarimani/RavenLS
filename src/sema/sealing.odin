package sema

import "core:odin/ast"

resolve_package :: proc(session: ^Session, directory: string) -> (symbols: int, is_complete: bool) {
	c := program_of(session)
	c.is_aborted = false
	package_ := package_at(c, directory)
	load_package(c, package_)
	c.steps = 0
	for &file in package_.files {
		if !file.is_built {
			continue
		}
		for i in 0 ..< len(file.table.all) {
			if !is_active(c, &file, file.table.all[i].condition) {
				continue
			}
			symbol := symbol_of_declaration(c, &file, i)
			c.owner = symbol.scope.owner
			resolve_symbol(c, symbol)
			c.owner = &c.scratch
			symbols += 1
		}
	}
	if !package_.knows_methods {
		collect_methods(package_)
	}
	return symbols, !c.is_aborted
}

imported_by :: proc(session: ^Session, directory: string, allocator := context.allocator) -> []string {
	c := program_of(session)
	package_ := package_at(c, directory)
	load_package(c, package_)
	found := make([dynamic]string, allocator)
	for &file in package_.files {
		if !file.is_built {
			continue
		}
		for declaration, i in file.table.all {
			if _, is_import := declaration.node.derived.(^ast.Import_Decl); !is_import {
				continue
			}
			if imported := symbol_of_declaration(c, &file, i).imported; imported != nil {
				append(&found, imported.directory)
			}
		}
	}
	return found[:]
}
