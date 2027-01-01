package attributes

import "../../lsp"
import "../../request"
import "../../workspace"
import "core:fmt"
import "core:slice"
import "core:strings"

@(private = "file")
UNKNOWN :: "Unknown attribute element name '"

@(private)
offer_attributes :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.QUICK_FIX, params.ctx.only) || !request.can_run_commands(ctx.client) {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	actions := make([dynamic]lsp.Code_Action)
	offered := make([dynamic]string, context.temp_allocator)
	for diagnostic in params.ctx.diagnostics {
		name := unknown_name(diagnostic.message) or_continue
		if slice.contains(offered[:], name) {
			continue
		}
		solved := request.find_solved(ctx, params, fmt.tprintf("%s%s'", UNKNOWN, name), start, end)
		if len(solved) == 0 || !can_be_added(ctx, name) {
			continue
		}
		append(&offered, name)
		title := fmt.aprintf(`Add custom attribute "%s"`, name)
		append(&actions, lsp.Code_Action {
			title       = title,
			kind        = lsp.QUICK_FIX,
			diagnostics = solved,
			command     = lsp.Command{title, COMMAND, request.command_arguments(Addition{{ctx.file.uri}, name})},
		})
	}
	return actions[:]
}

@(private = "file")
unknown_name :: proc(message: string) -> (name: string, ok: bool) {
	place := strings.index(message, UNKNOWN)
	if place < 0 {
		return
	}
	rest := message[place + len(UNKNOWN):]
	length := strings.index_byte(rest, '\'')
	if length < 0 {
		return
	}
	name = rest[:length]
	return name, workspace.is_attribute_name(name)
}

@(private = "file")
can_be_added :: proc(ctx: ^request.Context, name: string) -> bool {
	config := workspace.locate_config(ctx.view.settings.roots, ctx.file.path, context.temp_allocator) or_else {}
	_, outcome := workspace.add_custom_attribute(config.content, name, context.temp_allocator)
	return outcome == .Added
}
