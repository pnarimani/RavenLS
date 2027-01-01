package attributes

import "../../request"
import "../../workspace"

@(private)
add_attribute :: proc(ctx: ^request.Context, addition: Addition) -> Maybe(bool) {
	if !workspace.is_attribute_name(addition.name) {
		request.fail(ctx, .Invalid_Params, "this is not the name of an attribute")
		return nil
	}
	return request.change_config(ctx, addition.text_document.uri, "The custom attribute was not added", addition.name, edit_config)
}

@(private = "file")
edit_config :: proc(config: workspace.Config_Location, name: string) -> (edited: string, outcome: workspace.Config_Edit, problem: string) {
	edited, outcome = workspace.add_custom_attribute(config.content, name)
	return
}
