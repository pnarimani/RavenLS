package request

import "../index"
import "../sema"
import "../syntax"
import "../workspace"
import "core:os"

compiles_here :: proc(ctx: ^Context, declaration: ^index.Declaration) -> bool {
	if ctx.view.settings.configuration_index == 0 {
		return true
	}
	draft, is_read := draft_here(ctx, declaration.path, declaration.pkg.import_path)
	if !is_read || !draft.is_active {
		return false
	}
	is_conditional := false
	for found in draft.declarations {
		if found.name != declaration.name {
			continue
		}
		if .Conditional not_in found.flags {
			return true
		}
		is_conditional = true
	}
	return is_conditional && sema.is_declared_in(&ctx.resolver, declaration.pkg.directory, declaration.name)
}

is_package_compiled_here :: proc(ctx: ^Context, directory: string) -> bool {
	if ctx.view.settings.configuration_index == 0 {
		return true
	}
	for path in package_files(ctx, directory) {
		file := file_at(ctx, path)
		if file != nil && workspace.belongs_to_target(os.base(path), syntax.tree(file).tags[:], ctx.view.settings.target) {
			return true
		}
	}
	return false
}

@(private = "file")
draft_here :: proc(ctx: ^Context, path, import_path: string) -> (draft: index.Draft, ok: bool) {
	if known, is_known := ctx.drafts[path]; is_known {
		return known, true
	}
	file := file_at(ctx, path)
	if file == nil {
		return
	}
	draft = index.draft_file(file, {import_path = import_path}, ctx.view.settings)
	ctx.drafts[file.path] = draft
	return draft, true
}
