package completion

import "../../index"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../workspace"
import "core:strings"

@(private = "file")
MAX_FOUND :: 200

@(private = "file")
IMPORT_PENALTY :: 80

@(private = "file")
SAME_TYPE_BONUS :: 60

@(private)
Import :: struct {
	path:  string,
	alias: string,
}

@(private = "file")
Access :: struct {
	name:   string,
	source: string,
	needed: Import,
}

@(private = "file")
TYPES :: bit_set[index.Kind;u16]{.Struct, .Union, .Enum, .Bit_Set, .Bit_Field, .Type, .Alias}

@(private = "file")
PROCEDURES :: bit_set[index.Kind;u16]{.Procedure, .Procedure_Group}

@(private = "file")
UNUSABLE :: index.Flags{.Package_Private, .File_Private, .Builtin, .Test}

@(private = "file")
is_index_ready :: proc(c: ^Completer) -> bool {
	snapshot := c.ctx.view.index
	c.is_incomplete ||= snapshot == nil || !snapshot.is_complete
	return snapshot != nil
}

@(private)
offer_other_packages :: proc(c: ^Completer) {
	if c.prefix == "" || !is_index_ready(c) {
		return
	}
	find_visible_names(c)
	own_directory := workspace.directory_of(c.ctx.file.path)
	accesses := make(map[string]Access, context.temp_allocator)
	expected := type_text(c, c.expected) if c.expected != nil else ""
	query := index.Search_Query {
		text       = c.prefix,
		limit      = MAX_FOUND,
		leaves_out = UNUSABLE,
		kinds      = kinds_for(c.slot),
	}
	found := index.search(c.ctx.view.index, query, &c.ctx.cancellation, context.temp_allocator)
	c.is_incomplete ||= len(found) == MAX_FOUND
	for &declaration in found {
		pkg := &declaration.pkg
		if !is_importable(pkg, own_directory) {
			continue
		}
		access, is_known := accesses[pkg.directory]
		if !is_known {
			access = access_to(c, pkg, own_directory)
			accesses[pkg.directory] = access
		}
		bonus := i32(SAME_TYPE_BONUS) if expected != "" && gives_type(&declaration, expected) else 0
		offer(c, {
			label       = strings.concatenate({access.name, ".", declaration.name}),
			filter      = declaration.name,
			kind        = kind_of_declaration(declaration.kind),
			declaration = &declaration,
			needed      = access.needed,
			detail      = access.source,
		}, bonus - IMPORT_PENALTY - deprecated_penalty(&declaration))
	}
	offer_packages(c, own_directory)
}

@(private = "file")
kinds_for :: proc(slot: Slot) -> bit_set[index.Kind;u16] {
	#partial switch slot {
	case .Type:
		return TYPES
	case .Procedure_Name:
		return PROCEDURES
	}
	return ~bit_set[index.Kind;u16]{.Foreign_Library}
}

@(private = "file")
is_importable :: proc(pkg: ^index.Package, own_directory: string) -> bool {
	return pkg.is_for_target && !pkg.is_outside && pkg.directory != own_directory && pkg.name != "main"
}

@(private = "file")
gives_type :: proc(declaration: ^index.Declaration, expected: string) -> bool {
	if declaration.kind == .Procedure {
		_, _, results := strings.partition(declaration.signature, "-> ")
		return results == expected
	}
	return declaration.type == expected
}

@(private = "file")
deprecated_penalty :: proc(declaration: ^index.Declaration) -> i32 {
	return DEPRECATED_PENALTY if .Deprecated in declaration.flags else 0
}

@(private = "file")
offer_packages :: proc(c: ^Completer, own_directory: string) {
	for &pkg in index.packages(c.ctx.view.index, c.prefix, context.temp_allocator) {
		if !is_importable(&pkg, own_directory) {
			continue
		}
		access := access_to(c, &pkg, own_directory)
		if access.needed.path != "" {
			offer(c, {label = access.name, kind = .Module, needed = access.needed, detail = access.source}, -IMPORT_PENALTY)
		}
	}
}

@(private)
offer_names_of_missing_package :: proc(c: ^Completer, name: string) {
	if !is_index_ready(c) {
		return
	}
	find_visible_names(c)
	if find_visible(c, name) != nil {
		return
	}
	own_directory := workspace.directory_of(c.ctx.file.path)
	kinds := kinds_for(c.purpose)
	for &pkg in index.packages(c.ctx.view.index, name, context.temp_allocator) {
		if !is_importable(&pkg, own_directory) {
			continue
		}
		access := access_to(c, &pkg, own_directory)
		if access.name != name {
			continue
		}
		declarations := index.declarations_in_package(c.ctx.view.index, pkg.directory, context.temp_allocator)
		for &declaration in declarations {
			if declaration.kind not_in kinds || declaration.flags & UNUSABLE != {} {
				continue
			}
			offer(c, {
				label       = declaration.name,
				kind        = kind_of_declaration(declaration.kind),
				declaration = &declaration,
				needed      = access.needed,
				detail      = access.source,
			}, -deprecated_penalty(&declaration))
		}
	}
}

@(private = "file")
find_visible :: proc(c: ^Completer, name: string) -> ^sema.Symbol {
	for visible in c.visible {
		if visible.symbol.name == name {
			return visible.symbol
		}
	}
	return nil
}

@(private = "file")
access_to :: proc(c: ^Completer, pkg: ^index.Package, own_directory: string) -> (access: Access) {
	path := pkg.import_path if pkg.import_path != "" else workspace.relative_path(own_directory, pkg.directory)
	access.source = path
	for visible in c.visible {
		if visible.symbol.kind == .Import && visible.symbol.imported != nil && visible.symbol.imported.directory == pkg.directory {
			access.name = visible.symbol.name
			return
		}
	}
	access.needed.path = path
	access.name = pkg.import_name if pkg.import_name != "" else pkg.name
	if find_visible(c, access.name) != nil {
		access.name = strings.concatenate({qualifier_of(pkg.import_path if pkg.import_path != "" else pkg.directory), "_", access.name})
	}
	if access.name != pkg.import_name {
		access.needed.alias = access.name
	}
	return
}

@(private = "file")
qualifier_of :: proc(path: string) -> string {
	last := strings.last_index_any(path, `:/\`)
	outer := path[:max(last, 0)]
	folder := outer[strings.last_index_any(outer, `:/\`) + 1:]
	for i in 0 ..< len(folder) {
		switch folder[i] {
		case 'a' ..= 'z', 'A' ..= 'Z', '_':
		case '0' ..= '9':
			if i == 0 {
				return "other"
			}
		case:
			return "other"
		}
	}
	return folder if folder != "" else "other"
}

@(private)
import_edit :: proc(c: ^Completer, needed: Import) -> []lsp.Text_Edit {
	if known, is_known := c.import_edits[needed.path]; is_known {
		return known
	}
	edits: []lsp.Text_Edit
	if edit, is_possible := request.add_import(c.ctx, c.ctx.file, needed.path, needed.alias); is_possible {
		edits = make([]lsp.Text_Edit, 1)
		edits[0] = edit
	}
	if c.import_edits == nil {
		c.import_edits = make(map[string][]lsp.Text_Edit, context.temp_allocator)
	}
	c.import_edits[needed.path] = edits
	return edits
}

@(private = "file")
kind_of_declaration :: proc(kind: index.Kind) -> lsp.Completion_Item_Kind {
	switch kind {
	case .Procedure, .Procedure_Group:
		return .Function
	case .Struct, .Union, .Bit_Field:
		return .Struct
	case .Enum, .Bit_Set:
		return .Enum
	case .Type, .Alias:
		return .Class
	case .Constant:
		return .Constant
	case .Variable:
		return .Variable
	case .Foreign_Library:
		return .Module
	}
	return .Variable
}
