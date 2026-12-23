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
IMPORT_PENALTY :: index.CLASS + 200

@(private = "file")
SAME_TYPE_BONUS :: 60

@(private = "file")
Access :: struct {
	name:   string,
	source: string,
	needed: request.New_Import,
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
	if c.prefix == "" {
		c.is_incomplete = true
		return
	}
	if !is_index_ready(c) {
		return
	}
	find_visible_names(c)
	find_imports(c)
	accesses := make(map[string]Access, context.temp_allocator)
	expected := type_text(c, c.expected) if c.expected != nil else ""
	imported := make([dynamic]string, context.temp_allocator)
	for directory in c.imports.known {
		append(&imported, directory)
	}
	query := index.Importable_Query{c.prefix, MAX_FOUND, kinds_for(c.slot), c.importers, imported[:]}
	found := index.search_importable(c.ctx.view.index, query, &c.ctx.cancellation, context.temp_allocator)
	c.is_incomplete ||= len(found) == MAX_FOUND
	for &declaration in found {
		pkg := &declaration.pkg
		access, is_known := accesses[pkg.directory]
		if !is_known {
			access = access_to(c, pkg)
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
			order       = distance_of(access.source, pkg),
		}, bonus - penalty_of_import(access, pkg) - deprecated_penalty(&declaration))
	}
	offer_packages(c)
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
is_importable :: proc(c: ^Completer, pkg: ^index.Package) -> bool {
	return pkg.is_for_target && !pkg.is_outside && pkg.name != "main" && !index.is_importer(c.importers, pkg.directory)
}

@(private = "file")
penalty_of_import :: proc(access: Access, pkg: ^index.Package) -> i32 {
	if access.needed.path == "" {
		return 0
	}
	return IMPORT_PENALTY + (index.CLASS if index.is_rarely_imported(pkg^) else 0)
}

@(private = "file")
distance_of :: proc(import_path: string, pkg: ^index.Package) -> i32 {
	folders := i32(strings.count(import_path, "/") - strings.count(import_path, "../"))
	if pkg.is_in_workspace {
		return folders
	}
	return folders + (100 if strings.has_prefix(import_path, "core:") else 101)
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
offer_packages :: proc(c: ^Completer) {
	for &pkg in index.packages(c.ctx.view.index, c.prefix, context.temp_allocator) {
		if !is_importable(c, &pkg) {
			continue
		}
		access := access_to(c, &pkg)
		if access.needed.path != "" {
			offer(c, {label = access.name, kind = .Module, needed = access.needed, detail = access.source, order = distance_of(access.source, &pkg)}, -penalty_of_import(access, &pkg))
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
	find_imports(c)
	kinds := kinds_for(c.purpose)
	for &pkg in index.packages(c.ctx.view.index, name, context.temp_allocator) {
		if !is_importable(c, &pkg) {
			continue
		}
		access := access_to(c, &pkg)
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
access_to :: proc(c: ^Completer, pkg: ^index.Package) -> (access: Access) {
	name, is_imported := c.imports.known[pkg.directory]
	if is_imported {
		return {name, request.path_to_package(c.ctx, c.ctx.file, pkg^), {}}
	}
	access.name, access.needed = request.name_new_import(c.ctx, c.ctx.file, &c.imports, pkg^)
	access.source = access.needed.path
	return
}

@(private = "file")
find_imports :: proc(c: ^Completer) {
	c.imports = request.read_import_names(c.ctx, c.ctx.file)
	c.importers = index.importers_of(c.ctx.view.index, workspace.directory_of(c.ctx.file.path), context.temp_allocator)
	for visible in c.visible {
		if visible.symbol.kind == .Import {
			continue
		}
		c.imports.taken[visible.symbol.name] = true
		for directory, name in c.imports.known {
			if name == visible.symbol.name {
				delete_key(&c.imports.known, directory)
				break
			}
		}
	}
}

@(private)
import_edit :: proc(c: ^Completer, needed: request.New_Import) -> []lsp.Text_Edit {
	if known, is_known := c.import_edits[needed]; is_known {
		return known
	}
	if c.import_edits == nil {
		c.import_edits = make(map[request.New_Import][]lsp.Text_Edit, context.temp_allocator)
	}
	edits := request.add_imports(c.ctx, c.ctx.file, {needed})
	c.import_edits[needed] = edits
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
