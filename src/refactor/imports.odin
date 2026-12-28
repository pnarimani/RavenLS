package refactor

import "../index"
import "../request"
import "../snapshot"
import "../syntax"
import "../text"
import "../usages"
import "../workspace"
import "core:strings"

@(private)
File_Imports :: struct {
	path:   string,
	names:  request.Import_Names,
	wanted: [dynamic]request.New_Import,
}

@(private = "file")
NOT_IMPORTABLE :: "the package of a name here cannot be imported"

package_alias :: proc(plan: ^Plan, file: ^syntax.File, directory: string) -> (alias: string, reason: Reason) {
	ctx := plan.search.ctx
	imports := imports_of_file(plan, file)
	if known, is_known := imports.names.known[directory]; is_known {
		return known, nil
	}
	if ctx.view.index == nil {
		return "", INCOMPLETE
	}
	pkg, is_indexed := index.find_package(ctx.view.index, directory)
	if !is_indexed {
		return "", NOT_IMPORTABLE
	}
	importers := index.importers_of(ctx.view.index, workspace.directory_of(file.path), context.temp_allocator)
	if index.is_importer(importers, directory) {
		return "", "importing the package would be a cycle"
	}
	name, needed, is_reachable := request.name_new_import(ctx, file, &imports.names, pkg)
	if !is_reachable {
		return "", NOT_IMPORTABLE
	}
	imports.names.taken[name] = true
	imports.names.known[strings.clone(directory)] = name
	append(&imports.wanted, needed)
	plan.is_sorted = false
	return name, nil
}

@(private = "file")
imports_of_file :: proc(plan: ^Plan, file: ^syntax.File) -> ^File_Imports {
	for imports in plan.imports {
		if imports.path == file.path {
			return imports
		}
	}
	imports := new(File_Imports)
	imports.path = strings.clone(file.path)
	imports.names = request.read_import_names(plan.search.ctx, file)
	snapshot.pin_file(plan.search.files, file)
	imports.wanted = make([dynamic]request.New_Import)
	append(&plan.imports, imports)
	return imports
}

@(private)
add_planned_imports :: proc(plan: ^Plan) {
	ctx := plan.search != nil ? plan.search.ctx : nil
	for imports in plan.imports {
		if len(imports.wanted) == 0 {
			continue
		}
		file := usages.file_at(plan.search, imports.path)
		for edit in request.add_imports(ctx, file, imports.wanted[:]) {
			start := text.offset_at(file.text, file.lines, edit.range.start, ctx.client.encoding)
			end := text.offset_at(file.text, file.lines, edit.range.end, ctx.client.encoding)
			add_edit(plan, imports.path, {start = start, end = end, text = edit.new_text, name_at = MOVES})
		}
		clear(&imports.wanted)
	}
}
