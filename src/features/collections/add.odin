package collections

import "../../lsp"
import "../../request"
import "../../workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:unicode"

@(private = "file")
writing: sync.Mutex

@(private)
add_collection :: proc(ctx: ^request.Context, addition: Addition) -> Maybe(bool) {
	roots := ctx.view.settings.roots
	if strings.index_proc(addition.directory, unicode.is_control) >= 0 {
		request.fail(ctx, .Invalid_Params, "the folder has control characters")
		return nil
	}
	folder, _ := os.clean_path(addition.directory, context.allocator)
	if !workspace.is_collection_name(addition.name) || !is_folder_of_the_workspace(roots, folder) {
		request.fail(ctx, .Invalid_Params, "this folder cannot be a collection of the workspace")
		return nil
	}
	document, _ := workspace.path_from_uri(addition.text_document.uri)

	sync.guard(&writing)
	config, is_found := workspace.locate_config(roots, workspace.canonical_path(document))
	if !is_found {
		report(ctx, fmt.aprintf("there is no %s that can be changed", workspace.CONFIG_NAME))
		return nil
	}
	relative, is_reachable := workspace.relative_path(config.directory, folder)
	if !is_reachable {
		report(ctx, fmt.aprintf("%s is on another drive than %s", folder, config.path))
		return nil
	}
	edited, outcome := workspace.add_collection(config.content, addition.name, relative if relative != "" else ".")
	switch outcome {
	case .Unreadable:
		report(ctx, fmt.aprintf("%s is not valid", config.path))
		return nil
	case .Unwritable:
		report(ctx, fmt.aprintf("%s cannot be changed without breaking it", config.path))
		return nil
	case .Added:
		if problem := workspace.write_config(config.path, edited); problem != "" {
			report(ctx, fmt.aprintf("%s could not be written: %s", config.path, problem))
			return nil
		}
	case .Present:
	}
	request.report_change(ctx, config.path)
	return true
}

@(private = "file")
is_folder_of_the_workspace :: proc(roots: []string, folder: string) -> bool {
	if !os.is_absolute_path(folder) || !os.is_directory(folder) {
		return false
	}
	for root in roots {
		if workspace.is_inside(folder, root) {
			return true
		}
	}
	return false
}

@(private = "file")
report :: proc(ctx: ^request.Context, problem: string) {
	message := fmt.aprintf("The collection was not added: %s", problem)
	request.notify(ctx, "window/showMessage", lsp.Show_Message_Params{.Error, message})
}
