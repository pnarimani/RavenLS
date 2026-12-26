package request

import "../index"
import "../sema"
import "../syntax"
import "../workspace"
import "core:os"

@(private)
Draft_Of :: struct {
	file:          syntax.File_Id,
	configuration: int,
}

compiles_here :: proc(ctx: ^Context, declaration: ^index.Declaration) -> bool {
	configuration := configuration_of_file(ctx)
	if configuration == 0 {
		return true
	}
	settings := workspace.settings_of_configuration(ctx.view.settings, configuration)
	draft, is_read := draft_here(ctx, settings, declaration.path, declaration.pkg.import_path)
	if !is_read || !draft.is_active {
		return false
	}
	is_conditional := false
	for found in draft.declarations {
		if found.name != declaration.name || .Untaken in found.flags {
			continue
		}
		if .Conditional not_in found.flags {
			return true
		}
		is_conditional = true
	}
	return is_conditional && (configuration != ctx.view.settings.configuration_index || sema.is_declared_in(&ctx.resolver, declaration.pkg.directory, declaration.name))
}

@(private)
is_package_compiled_here :: proc(ctx: ^Context, settings: ^workspace.Settings, directory: string) -> bool {
	if settings.configuration_index == 0 {
		return true
	}
	for path in workspace.list_package_files(directory, settings.target, context.temp_allocator) {
		file := file_at(ctx, path)
		if file != nil && workspace.belongs_to_target(os.base(path), syntax.tree(file).tags[:], settings.target) {
			return true
		}
	}
	return false
}

@(private)
is_drafted_in :: proc(ctx: ^Context, settings: ^workspace.Settings, directory, name: string) -> bool {
	for path in workspace.list_package_files(directory, settings.target, context.temp_allocator) {
		draft, is_read := draft_here(ctx, settings, path, "")
		if !is_read || !draft.is_active {
			continue
		}
		for found in draft.declarations {
			if found.name == name && .Untaken not_in found.flags {
				return true
			}
		}
	}
	return false
}

@(private = "file")
draft_here :: proc(ctx: ^Context, settings: ^workspace.Settings, path, import_path: string) -> (draft: index.Draft, ok: bool) {
	file := file_at(ctx, path)
	if file == nil {
		return
	}
	key := Draft_Of{file.id, settings.configuration_index}
	if known, is_known := ctx.drafts[key]; is_known {
		return known, true
	}
	draft = index.draft_file(file, {import_path = import_path}, settings)
	ctx.drafts[key] = draft
	return draft, true
}
