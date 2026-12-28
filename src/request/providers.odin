package request

import "../lsp"
import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"

COMPLETION :: "textDocument/completion"
COMPLETION_RESOLVE :: "completionItem/resolve"
CODE_ACTION :: "textDocument/codeAction"
CODE_ACTION_RESOLVE :: "codeAction/resolve"
EXECUTE_COMMAND :: "workspace/executeCommand"

@(private = "file", rodata)
SHARED_METHODS := []string{COMPLETION, COMPLETION_RESOLVE, CODE_ACTION, CODE_ACTION_RESOLVE, EXECUTE_COMMAND}

Completion_Provider :: struct {
	complete:           proc(ctx: ^Context, params: lsp.Completion_Params) -> lsp.Completion_List,
	resolve:            proc(ctx: ^Context, item: lsp.Completion_Item) -> lsp.Completion_Item,
	trigger_characters: []string,
}

Code_Action_Provider :: struct {
	offer:   proc(ctx: ^Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action,
	resolve: proc(ctx: ^Context, action: lsp.Code_Action) -> lsp.Code_Action,
	kinds:   []string,
}

Providers :: struct {
	methods:      map[string]Method,
	completion:   [dynamic]Completion_Provider,
	code_actions: [dynamic]Code_Action_Provider,
	commands:     map[string]Command,
	advertisers:  [dynamic]proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client),
}

collect_providers :: proc(features: []Feature, allocator := context.allocator) -> (providers: Providers, problem: string) {
	context.allocator = allocator
	providers.methods = make(map[string]Method)
	providers.completion = make([dynamic]Completion_Provider)
	providers.code_actions = make([dynamic]Code_Action_Provider)
	providers.commands = make(map[string]Command)
	providers.advertisers = make([dynamic]proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client))
	for feature in features {
		for method in feature.methods {
			switch {
			case slice.contains(SHARED_METHODS, method.name):
				problem = fmt.tprintf("%s is shared: register a provider instead of a method", method.name)
			case method.name in providers.methods:
				problem = fmt.tprintf("two features register %s", method.name)
			}
			providers.methods[method.name] = method
		}
		if feature.completion.complete != nil {
			completion := feature.completion
			completion.trigger_characters = slice.clone(completion.trigger_characters)
			append(&providers.completion, completion)
			if feature.completion.resolve != nil {
				providers.methods[COMPLETION_RESOLVE] = method(COMPLETION_RESOLVE, resolve_completion)
			}
		}
		if feature.code_actions.offer != nil {
			code_actions := feature.code_actions
			code_actions.kinds = slice.clone(code_actions.kinds)
			append(&providers.code_actions, code_actions)
			if feature.code_actions.resolve != nil {
				providers.methods[CODE_ACTION_RESOLVE] = method(CODE_ACTION_RESOLVE, resolve_code_action, stale = .Cancel_For_Any_Document)
			}
		}
		for command in feature.commands {
			if command.name in providers.commands {
				problem = fmt.tprintf("two features register the command %s", command.name)
			}
			providers.commands[command.name] = command
		}
		if feature.advertise != nil {
			append(&providers.advertisers, feature.advertise)
		}
	}
	if len(providers.completion) > 0 {
		providers.methods[COMPLETION] = method(COMPLETION, complete, follows = .Cursor)
	}
	if len(providers.code_actions) > 0 {
		providers.methods[CODE_ACTION] = method(CODE_ACTION, offer_code_actions, follows = .Branch)
	}
	if len(providers.commands) > 0 {
		providers.methods[EXECUTE_COMMAND] = {name = EXECUTE_COMMAND, stale = .Answer, run = execute_command}
	}
	return
}

destroy_providers :: proc(providers: Providers) {
	for provider in providers.completion {
		delete(provider.trigger_characters)
	}
	for provider in providers.code_actions {
		delete(provider.kinds)
	}
	delete(providers.methods)
	delete(providers.completion)
	delete(providers.code_actions)
	delete(providers.commands)
	delete(providers.advertisers)
}

advertise :: proc(providers: Providers, capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
	for advertiser in providers.advertisers {
		advertiser(capabilities, client)
	}
	if len(providers.completion) > 0 {
		characters := make([dynamic]string)
		for provider in providers.completion {
			append_new(&characters, provider.trigger_characters)
		}
		capabilities.completion_provider = lsp.Completion_Options{characters[:], COMPLETION_RESOLVE in providers.methods}
	}
	if len(providers.code_actions) > 0 {
		kinds := make([dynamic]string)
		for provider in providers.code_actions {
			append_new(&kinds, provider.kinds)
		}
		capabilities.code_action_provider = lsp.Code_Action_Options{kinds[:], CODE_ACTION_RESOLVE in providers.methods}
	}
	if len(providers.commands) > 0 {
		names := make([dynamic]string)
		for name in providers.commands {
			append(&names, name)
		}
		slice.sort(names[:])
		capabilities.execute_command_provider = lsp.Execute_Command_Options{names[:]}
	}
}

is_code_action_wanted :: proc(kind: string, only: []string) -> bool {
	if len(only) == 0 || kind == "" {
		return true
	}
	for wanted in only {
		if strings.has_prefix(kind, wanted) && (len(kind) == len(wanted) || kind[len(wanted)] == '.') {
			return true
		}
	}
	return false
}

@(private = "file")
execute_command :: proc(ctx: ^Context, id: lsp.Request_Id, raw_params: string) -> (response: string) {
	params: lsp.Execute_Command_Params
	if !lsp.decode(raw_params, &params) {
		fail(ctx, .Invalid_Params, "the parameters do not fit this method")
		return ""
	}
	command, is_known := ctx.providers.commands[params.command]
	if !is_known {
		fail(ctx, .Invalid_Params, "this server has no such command")
		return ""
	}
	argument: []byte
	if len(params.arguments) > 0 {
		argument, _ = json.marshal(params.arguments[0])
	}
	return command.run(ctx, id, string(argument))
}

@(private = "file")
complete :: proc(ctx: ^Context, params: lsp.Completion_Params) -> (merged: lsp.Completion_List) {
	items := make([dynamic]lsp.Completion_Item)
	outcome: Outcome
	is_resolvable := COMPLETION_RESOLVE in ctx.providers.methods
	for provider, i in ctx.providers.completion {
		list := provider.complete(ctx, params)
		if is_cancelled(ctx) {
			return
		}
		if succeeded(ctx, &outcome) {
			first := len(items)
			append(&items, ..list.items)
			if is_resolvable {
				for &item in items[first:] {
					item.provider = i
					item.configuration = ctx.view.settings.configuration_index
				}
			}
			merged.is_incomplete ||= list.is_incomplete
		}
	}
	report_if_all_failed(ctx, outcome)
	merged.items = items[:]
	lsp.cap_completions(&merged)
	return
}

@(private = "file")
offer_code_actions :: proc(ctx: ^Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	outcome: Outcome
	ctx.is_listing = true
	offers := offers_of(ctx, params, &outcome)
	also := make([dynamic]int)
	if !ctx.needs_turn {
		for reader in also_taking(ctx) {
			other: Outcome
			offers = agreed(ctx, offers, offers_of(reader, params, &other), build_of(reader))
			append(&also, reader.view.settings.configuration_index)
		}
	}
	if is_cancelled(ctx) {
		return nil
	}
	report_if_all_failed(ctx, outcome)
	is_resolvable := CODE_ACTION_RESOLVE in ctx.providers.methods
	resolves_commands := slice.contains(ctx.client.capabilities.text_document.code_action.resolve_support.properties, "command")
	merged := make([dynamic]lsp.Code_Action)
	for offered in offers {
		action := offered.action
		if is_resolvable {
			held: Maybe(lsp.Command)
			if resolves_commands && action.data != nil {
				held = action.command
				action.command = nil
			}
			action.data = tag(action.data, offered.provider, ctx.view.settings.configuration_index, also[:], held)
		}
		if is_code_action_wanted(action.kind, params.ctx.only) {
			append(&merged, action)
		}
	}
	return merged[:]
}

@(private = "file")
offers_of :: proc(ctx: ^Context, params: lsp.Code_Action_Params, outcome: ^Outcome) -> []Offered {
	offers := make([dynamic]Offered)
	for provider, i in ctx.providers.code_actions {
		actions := provider.offer(ctx, params)
		if is_cancelled(ctx) {
			return nil
		}
		if succeeded(ctx, outcome) {
			for action in actions {
				append(&offers, Offered{action, i})
			}
		}
	}
	return offers[:]
}

@(private = "file")
Outcome :: struct {
	first_failure: Failure,
	successes:     int,
}

@(private = "file")
succeeded :: proc(ctx: ^Context, outcome: ^Outcome) -> bool {
	if ctx.failure.code == .None {
		outcome.successes += 1
		return true
	}
	if outcome.first_failure.code == .None {
		outcome.first_failure = ctx.failure
	}
	ctx.failure = {}
	return false
}

@(private = "file")
report_if_all_failed :: proc(ctx: ^Context, outcome: Outcome) {
	if outcome.successes == 0 {
		ctx.failure = outcome.first_failure
	}
}

@(private = "file")
append_new :: proc(target: ^[dynamic]string, values: []string) {
	for value in values {
		if !slice.contains(target[:], value) {
			append(target, value)
		}
	}
}
