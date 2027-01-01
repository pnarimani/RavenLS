package default_context

import "../../files"
import "../../index"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../workspace"

@(private = "file")
PACKAGE :: "runtime"

@(private = "file")
IMPORT_PATH :: "base:runtime"

@(private)
Runtime :: struct {
	name:        string,
	path, alias: string,
	is_missing:  bool,
}

@(private)
find_runtime :: proc(ctx: ^request.Context) -> Runtime {
	if is_in_runtime(ctx) {
		return {}
	}
	for imported in syntax.list_imports(ctx.file, context.temp_allocator) {
		if imported.path == IMPORT_PATH && imported.alias != "_" {
			return {name = imported.alias if imported.alias != "" else PACKAGE}
		}
	}
	used := request.read_import_names(ctx, ctx.file)
	name, needed, _ := request.name_new_import(ctx, ctx.file, &used, index.Package{name = PACKAGE, import_name = PACKAGE, import_path = IMPORT_PATH})
	return {name, needed.path, needed.alias, true}
}

@(private)
is_hidden :: proc(ctx: ^request.Context, found: sema.Without_Context, runtime: Runtime) -> bool {
	if runtime.name == "" {
		return false
	}
	symbol := sema.name_in_the_way(&ctx.resolver, ctx.file, found.body.open.offset + 1, runtime.name)
	return symbol != nil && (runtime.is_missing || symbol.kind != .Import)
}

@(private = "file")
is_in_runtime :: proc(ctx: ^request.Context) -> bool {
	own_directory := files.directory_in_editor(ctx.view.root.store, ctx.view.settings, ctx.file, context.temp_allocator)
	directory, is_resolved := workspace.resolve_path(ctx.view.settings, own_directory, IMPORT_PATH, context.temp_allocator)
	return is_resolved && directory == own_directory
}
