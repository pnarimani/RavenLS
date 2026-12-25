package request

import "../lsp"
import "core:encoding/json"

@(private)
resolve_completion :: proc(ctx: ^Context, item: lsp.Completion_Item) -> lsp.Completion_Item {
	origin, data, is_tagged := read_tag(item.data, len(ctx.providers.completion))
	if !is_tagged || ctx.providers.completion[origin.provider].resolve == nil {
		return item
	}
	item := item
	item.data = data
	return_to(ctx, origin.configuration)
	resolved := ctx.providers.completion[origin.provider].resolve(ctx, item)
	resolved.provider = origin.provider
	resolved.configuration = origin.configuration
	return resolved
}

@(private)
resolve_code_action :: proc(ctx: ^Context, action: lsp.Code_Action) -> lsp.Code_Action {
	origin, data, is_tagged := read_tag(action.data, len(ctx.providers.code_actions))
	if !is_tagged || ctx.providers.code_actions[origin.provider].resolve == nil {
		return action
	}
	action := action
	action.data = data
	return_to(ctx, origin.configuration)
	resolved := ctx.providers.code_actions[origin.provider].resolve(ctx, action)
	resolved.data = tag(resolved.data, origin.provider, origin.configuration)
	return resolved
}

@(private)
tag :: proc(data: json.Value, provider, configuration: int) -> json.Value {
	tagged := make(json.Object)
	tagged["provider"] = json.Integer(provider)
	if configuration != 0 {
		tagged["configuration"] = json.Integer(configuration)
	}
	tagged["data"] = data
	return tagged
}

@(private = "file")
Origin :: struct {
	provider:      int,
	configuration: int,
}

@(private = "file")
read_tag :: proc(tagged: json.Value, provider_count: int) -> (origin: Origin, data: json.Value, ok: bool) {
	object := tagged.(json.Object) or_return
	origin.provider = number_in(object, "provider") or_return
	origin.configuration = number_in(object, "configuration") or_else 0
	return origin, object["data"], origin.provider >= 0 && origin.provider < provider_count
}

@(private = "file")
number_in :: proc(object: json.Object, name: string) -> (number: int, ok: bool) {
	#partial switch value in object[name] {
	case json.Integer:
		return int(value), true
	case json.Float:
		return int(value), true
	}
	return
}

@(private = "file")
return_to :: proc(ctx: ^Context, configuration: int) {
	if configuration > 0 && configuration < len(ctx.view.settings.configurations) && configuration != ctx.view.settings.configuration_index {
		reconfigure(ctx, configuration)
	}
}
