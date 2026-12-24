package request

import "../lsp"
import "core:fmt"
import "core:slice"
import "core:strings"

COMPLETION :: "textDocument/completion"
COMPLETION_RESOLVE :: "completionItem/resolve"
CODE_ACTION :: "textDocument/codeAction"
CODE_ACTION_RESOLVE :: "codeAction/resolve"

@(private = "file", rodata)
SHARED_METHODS := []string{COMPLETION, COMPLETION_RESOLVE, CODE_ACTION, CODE_ACTION_RESOLVE}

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
	advertisers:  [dynamic]proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client),
}

collect_providers :: proc(features: []Feature, allocator := context.allocator) -> (providers: Providers, problem: string) {
	context.allocator = allocator
	providers.methods = make(map[string]Method)
	providers.completion = make([dynamic]Completion_Provider)
	providers.code_actions = make([dynamic]Code_Action_Provider)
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
		if feature.advertise != nil {
			append(&providers.advertisers, feature.advertise)
		}
	}
	if len(providers.completion) > 0 {
		providers.methods[COMPLETION] = method(COMPLETION, complete)
	}
	if len(providers.code_actions) > 0 {
		providers.methods[CODE_ACTION] = method(CODE_ACTION, offer_code_actions)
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
	merged := make([dynamic]lsp.Code_Action)
	outcome: Outcome
	is_resolvable := CODE_ACTION_RESOLVE in ctx.providers.methods
	for provider, i in ctx.providers.code_actions {
		actions := provider.offer(ctx, params)
		if is_cancelled(ctx) {
			return nil
		}
		if !succeeded(ctx, &outcome) {
			continue
		}
		for &action in actions {
			if is_resolvable {
				action.data = tag(action.data, i)
			}
			if is_code_action_wanted(action.kind, params.ctx.only) {
				append(&merged, action)
			}
		}
	}
	report_if_all_failed(ctx, outcome)
	return merged[:]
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
