package request

import "../index"
import "../sema"
import "../syntax"
import "../workspace"
import "core:os"

compiles_here :: proc(ctx: ^Context, declaration: ^index.Declaration) -> bool {
	configuration := configuration_of_file(ctx)
	if configuration == 0 {
		return true
	}
	settings := workspace.settings_of_configuration(ctx.view.settings, configuration)
	compiled, is_read := compiled_here(ctx, settings, declaration.path, declaration.pkg.import_path)
	if !is_read || !compiled.is_active {
		return false
	}
	is_unconditional, is_declared := compiled.names[declaration.name]
	return is_unconditional || is_declared && (configuration != ctx.view.settings.configuration_index || sema.is_declared_in(&ctx.resolver, declaration.pkg.directory, declaration.name))
}

is_package_compiled_here :: proc(ctx: ^Context, directory: string) -> bool {
	configuration := configuration_of_file(ctx)
	if configuration == 0 {
		return true
	}
	target := ctx.view.settings.configurations[configuration].target
	for path in workspace.list_package_files(directory, target, context.temp_allocator) {
		file := file_at(ctx, path)
		if file != nil && workspace.belongs_to_target(os.base(path), syntax.tree(file).tags[:], target) {
			return true
		}
	}
	return false
}

@(private = "file")
compiled_here :: proc(ctx: ^Context, settings: ^workspace.Settings, path, import_path: string) -> (compiled: workspace.Compiled_File, ok: bool) {
	file := file_at(ctx, path)
	if file == nil {
		return
	}
	if known, is_known := workspace.compiled_file(settings, file.id); is_known {
		return known, true
	}
	draft := index.draft_file(file, {import_path = import_path}, settings, context.temp_allocator, lists_imports = false)
	names := make(map[string]bool, context.temp_allocator)
	for found in draft.declarations {
		names[found.name] ||= .Conditional not_in found.flags
	}
	return workspace.keep_compiled_file(settings, file.id, {draft.is_active, names}), true
}
