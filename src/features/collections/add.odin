package collections

import "../../request"
import "../../workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:unicode"

@(private)
add_collection :: proc(ctx: ^request.Context, addition: Addition) -> Maybe(bool) {
	if strings.index_proc(addition.directory, unicode.is_control) >= 0 {
		request.fail(ctx, .Invalid_Params, "the folder has control characters")
		return nil
	}
	folder, _ := os.clean_path(addition.directory, context.allocator)
	if !workspace.is_collection_name(addition.name) || !is_folder_of_the_workspace(ctx.view.settings.roots, folder) {
		request.fail(ctx, .Invalid_Params, "this folder cannot be a collection of the workspace")
		return nil
	}
	return request.change_config(ctx, addition.text_document.uri, "The collection was not added", Wanted{addition.name, folder}, edit_config)
}

@(private = "file")
Wanted :: struct {
	name, folder: string,
}

@(private = "file")
edit_config :: proc(config: workspace.Config_Location, wanted: Wanted) -> (edited: string, outcome: workspace.Config_Edit, problem: string) {
	relative, is_reachable := workspace.relative_path(config.directory, wanted.folder)
	if !is_reachable {
		problem = fmt.aprintf("%s is on another drive than %s", wanted.folder, config.path)
		return
	}
	edited, outcome = workspace.add_collection(config.content, wanted.name, relative if relative != "" else ".")
	return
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
