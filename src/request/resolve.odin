package request

import "../lsp"
import "core:encoding/json"
import "core:strings"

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
	resolve := ctx.providers.code_actions[origin.provider].resolve
	resolved := resolve(ctx, action)
	for configuration in origin.also {
		if ctx.needs_turn || ctx.failure.code != .None || configuration < 0 || configuration >= len(ctx.view.settings.configurations) {
			continue
		}
		reader := reader_for(ctx, configuration)
		theirs := resolve(reader, action)
		switch {
		case reader.failure.code != .None:
			ctx.failure = reader.failure
		case !is_same_change(resolved, theirs):
			fail(ctx, .Request_Failed, strings.concatenate({build_of(reader), " would change it differently"}))
		}
	}
	if command, is_held := origin.command.?; is_held {
		resolved.command = command
	}
	resolved.data = tag(resolved.data, origin.provider, origin.configuration, origin.also)
	return resolved
}

@(private)
tag :: proc(data: json.Value, provider, configuration: int, also: []int, command: Maybe(lsp.Command) = nil) -> json.Value {
	tagged := make(json.Object)
	tagged["provider"] = json.Integer(provider)
	if configuration != 0 {
		tagged["configuration"] = json.Integer(configuration)
	}
	if len(also) > 0 {
		others := make(json.Array)
		for other in also {
			append(&others, json.Integer(other))
		}
		tagged["also"] = others
	}
	if held, is_held := command.?; is_held {
		arguments := make(json.Array)
		append(&arguments, ..held.arguments)
		object := make(json.Object)
		object["title"] = json.String(held.title)
		object["command"] = json.String(held.command)
		object["arguments"] = arguments
		tagged["command"] = object
	}
	tagged["data"] = data
	return tagged
}

@(private = "file")
Origin :: struct {
	provider:      int,
	configuration: int,
	also:          []int,
	command:       Maybe(lsp.Command),
}

@(private = "file")
read_tag :: proc(tagged: json.Value, provider_count: int) -> (origin: Origin, data: json.Value, ok: bool) {
	object := tagged.(json.Object) or_return
	origin.provider = number_in(object, "provider") or_return
	origin.configuration = number_in(object, "configuration") or_else 0
	if others, has_others := object["also"].(json.Array); has_others {
		also := make([dynamic]int)
		for other in others {
			#partial switch value in other {
			case json.Integer:
				append(&also, int(value))
			case json.Float:
				append(&also, int(value))
			}
		}
		origin.also = also[:]
	}
	if held, has_command := object["command"].(json.Object); has_command {
		title := held["title"].(json.String) or_return
		name := held["command"].(json.String) or_return
		arguments := held["arguments"].(json.Array) or_return
		origin.command = lsp.Command{title, name, arguments[:]}
	}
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
