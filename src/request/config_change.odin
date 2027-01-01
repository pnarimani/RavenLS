package request

import "../lsp"
import "../workspace"
import "core:encoding/json"
import "core:fmt"
import "core:sync"

@(private = "file")
writing: sync.Mutex

can_run_commands :: proc(client: ^lsp.Client) -> bool {
	capabilities := client.capabilities
	return capabilities.workspace.execute_command != nil || capabilities.text_document.code_action.literal_support != nil
}

command_arguments :: proc(argument: $T) -> []json.Value {
	encoded, _ := json.marshal(argument, allocator = context.temp_allocator)
	arguments := make([]json.Value, 1)
	arguments[0], _ = json.parse(encoded)
	return arguments
}

change_config :: proc(
	ctx: ^Context,
	document_uri, failure: string,
	data: $T,
	change: proc(config: workspace.Config_Location, data: T) -> (edited: string, outcome: workspace.Config_Edit, problem: string),
) -> Maybe(bool) {
	document, _ := workspace.path_from_uri(document_uri)

	sync.guard(&writing)
	config, is_found := workspace.locate_config(ctx.view.settings.roots, workspace.canonical_path(document))
	if !is_found {
		report_unchanged(ctx, failure, fmt.aprintf("there is no %s that can be changed", workspace.CONFIG_NAME))
		return nil
	}
	edited, outcome, problem := change(config, data)
	if problem != "" {
		report_unchanged(ctx, failure, problem)
		return nil
	}
	switch outcome {
	case .Unreadable:
		report_unchanged(ctx, failure, fmt.aprintf("%s is not valid", config.path))
		return nil
	case .Unwritable:
		report_unchanged(ctx, failure, fmt.aprintf("%s cannot be changed without breaking it", config.path))
		return nil
	case .Added:
		if unwritten := workspace.write_config(config.path, edited); unwritten != "" {
			report_unchanged(ctx, failure, fmt.aprintf("%s could not be written: %s", config.path, unwritten))
			return nil
		}
	case .Present:
	}
	report_change(ctx, config.path)
	return true
}

@(private = "file")
report_unchanged :: proc(ctx: ^Context, failure, problem: string) {
	message := fmt.aprintf("%s: %s", failure, problem)
	notify(ctx, "window/showMessage", lsp.Show_Message_Params{.Error, message})
}
