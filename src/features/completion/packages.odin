package completion

import "../../index"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../workspace"
import "core:odin/ast"
import "core:strings"

@(private = "file")
MAX_FOUND :: 200

@(private = "file")
IMPORT_PENALTY :: index.CLASS + 200

@(private = "file")
SAME_TYPE_BONUS :: 60

@(private = "file")
OUT_OF_THE_WAY_PENALTY :: 40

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

@(private)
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
	source := request.candidates(c.ctx)
	query := index.Importable_Query{c.prefix, MAX_FOUND, kinds_for(c.slot), c.importers, imported[:], source.with_untaken}
	found := index.search_importable(source.index, query, &c.ctx.cancellation, context.temp_allocator)
	c.is_incomplete ||= len(found) == MAX_FOUND || source.is_waiting
	for &declaration in found {
		if !request.is_available(c.ctx, &declaration) {
			continue
		}
		pkg := &declaration.pkg
		access, is_known := accesses[pkg.directory]
		if !is_known {
			access = access_to(c, pkg)
			accesses[pkg.directory] = access
		}
		if access.name == "" {
			continue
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

@(private)
is_importable :: proc(c: ^Completer, pkg: ^index.Package) -> bool {
	if directory, is_taken := c.package_names[pkg.name]; is_taken && directory != pkg.directory {
		return false
	}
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
is_out_of_the_way :: proc(access: Access) -> bool {
	path := access.needed.path
	for folder in strings.split_iterator(&path, "/") {
		switch folder {
		case "tests", "test", "testdata", "fixtures", "generated", "example", "examples":
			return true
		}
	}
	return false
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
	for &pkg in index.packages(request.candidates(c.ctx).index, c.prefix, context.temp_allocator) {
		if !is_importable(c, &pkg) || !request.is_package_available(c.ctx, pkg.directory) {
			continue
		}
		access := access_to(c, &pkg)
		if access.needed.path != "" {
			penalty := penalty_of_import(access, &pkg) + (OUT_OF_THE_WAY_PENALTY if is_out_of_the_way(access) else 0)
			offer(c, {label = access.name, kind = .Module, needed = access.needed, detail = access.source, order = distance_of(access.source, &pkg)}, -penalty)
		}
	}
}

@(private)
offer_names_of_missing_package :: proc(c: ^Completer, operand: ^ast.Ident) {
	if !is_index_ready(c) {
		return
	}
	find_visible_names(c)
	if find_visible(c, operand.name) != nil {
		return
	}
	find_imports(c)
	source := request.candidates(c.ctx)
	c.is_incomplete ||= source.is_waiting
	found := index.packages(source.index, operand.name, context.temp_allocator)
	for &pkg in found {
		if name, is_imported := c.imports.known[pkg.directory]; is_imported && pkg.import_name == operand.name {
			renaming := make([]lsp.Text_Edit, 1)
			renaming[0] = {request.range_of(c.ctx, c.ctx.file, operand.pos.offset, operand.end.offset), name}
			offer_declarations(c, &pkg, access_to(c, &pkg), renaming)
			return
		}
	}
	for &pkg in found {
		if !is_importable(c, &pkg) {
			continue
		}
		access := access_to(c, &pkg)
		if access.name == operand.name {
			offer_declarations(c, &pkg, access, nil)
		}
	}
}

@(private = "file")
offer_declarations :: proc(c: ^Completer, pkg: ^index.Package, access: Access, edits: []lsp.Text_Edit) {
	kinds := kinds_for(c.purpose)
	order := distance_of(access.source, pkg)
	penalty := i32(OUT_OF_THE_WAY_PENALTY) if is_out_of_the_way(access) else 0
	source := request.candidates(c.ctx)
	declarations := index.declarations_in_package(source.index, pkg.directory, context.temp_allocator, with_untaken = source.with_untaken)
	for &declaration in declarations {
		if declaration.kind not_in kinds || declaration.flags & UNUSABLE != {} || !request.is_available(c.ctx, &declaration) {
			continue
		}
		offer(c, {
			label       = declaration.name,
			kind        = kind_of_declaration(declaration.kind),
			declaration = &declaration,
			needed      = access.needed,
			detail      = access.source,
			edits       = edits,
			order       = order,
		}, -deprecated_penalty(&declaration) - penalty)
	}
}

@(private)
find_visible :: proc(c: ^Completer, name: string) -> ^sema.Symbol {
	for visible in c.visible {
		if visible.symbol.name == name {
			return visible.symbol
		}
	}
	return nil
}

@(private)
access_to :: proc(c: ^Completer, pkg: ^index.Package) -> (access: Access) {
	name, is_imported := c.imports.known[pkg.directory]
	if is_imported {
		source, _ := request.path_to_package(c.ctx, c.ctx.file, pkg^)
		return {name, source, {}}
	}
	new_name, needed, is_reachable := request.name_new_import(c.ctx, c.ctx.file, &c.imports, pkg^)
	return {new_name, needed.path, needed} if is_reachable else {}
}

@(private)
find_imports :: proc(c: ^Completer) {
	c.imports = request.read_import_names(c.ctx, c.ctx.file)
	own_directory := workspace.directory_of(c.ctx.file.path)
	c.importers = index.importers_of(c.ctx.view.index, own_directory, context.temp_allocator)
	c.package_names = make(map[string]string, context.temp_allocator)
	c.package_names[syntax.tree(c.ctx.file).pkg_name] = own_directory
	reached := make([dynamic]string, context.temp_allocator)
	append(&reached, own_directory)
	for directory in c.imports.known {
		if pkg, is_found := index.find_package(c.ctx.view.index, directory); is_found {
			c.package_names[pkg.name] = directory
		}
		append(&reached, directory)
	}
	for pkg in index.imported_packages(c.ctx.view.index, reached[:], context.temp_allocator) {
		if pkg.name != "" && pkg.name not_in c.package_names {
			c.package_names[pkg.name] = pkg.directory
		}
	}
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

@(private)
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
