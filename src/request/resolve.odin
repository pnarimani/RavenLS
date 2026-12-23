package request

import "../lsp"
import "core:encoding/json"

@(private)
resolve_completion :: proc(ctx: ^Context, item: lsp.Completion_Item) -> lsp.Completion_Item {
	provider, data, is_tagged := read_tag(item.data, len(ctx.providers.completion))
	if !is_tagged || ctx.providers.completion[provider].resolve == nil {
		return item
	}
	item := item
	item.data = data
	resolved := ctx.providers.completion[provider].resolve(ctx, item)
	resolved.provider = provider
	return resolved
}

@(private)
resolve_code_action :: proc(ctx: ^Context, action: lsp.Code_Action) -> lsp.Code_Action {
	provider, data, is_tagged := read_tag(action.data, len(ctx.providers.code_actions))
	if !is_tagged || ctx.providers.code_actions[provider].resolve == nil {
		return action
	}
	action := action
	action.data = data
	resolved := ctx.providers.code_actions[provider].resolve(ctx, action)
	resolved.data = tag(resolved.data, provider)
	return resolved
}

@(private)
tag :: proc(data: json.Value, provider: int) -> json.Value {
	tagged := make(json.Object)
	tagged["provider"] = json.Integer(provider)
	tagged["data"] = data
	return tagged
}

@(private = "file")
read_tag :: proc(tagged: json.Value, provider_count: int) -> (provider: int, data: json.Value, ok: bool) {
	object := tagged.(json.Object) or_return
	#partial switch number in object["provider"] {
	case json.Integer:
		provider = int(number)
	case json.Float:
		provider = int(number)
	case:
		return
	}
	return provider, object["data"], provider >= 0 && provider < provider_count
}
