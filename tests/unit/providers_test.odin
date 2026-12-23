package unit_tests

import "../../src/lsp"
import "../../src/request"
import "../testkit"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
items_of :: proc(labels: ..string) -> lsp.Completion_List {
	items := make([]lsp.Completion_Item, len(labels))
	for label, i in labels {
		items[i].label = label
	}
	return {items = items}
}

@(private = "file")
complete_members :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	return items_of("health", "name")
}

@(private = "file")
complete_imports :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	return items_of("strings")
}

@(private = "file")
fail_to_complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	request.fail(ctx, .Request_Failed, "this provider is broken")
	return {}
}

@(private = "file")
complete_everything :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	items := make([]lsp.Completion_Item, lsp.MAX_COMPLETIONS + 1)
	for &item, i in items {
		item.label = fmt.aprintf("item%05d", len(items) - i)
	}
	return {items = items}
}

@(private = "file")
offer_fix :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	return slice.clone([]lsp.Code_Action{{title = "Import strings", kind = lsp.QUICK_FIX}})
}

@(private = "file")
offer_refactoring :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	return slice.clone([]lsp.Code_Action{{title = "Invert if", kind = lsp.REFACTOR_REWRITE}})
}

@(private = "file")
fail_to_offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	request.fail(ctx, .Request_Failed, "this provider is broken")
	return nil
}

@(private = "file")
connect_providers :: proc(t: ^testing.T, features: []request.Feature) -> ^testkit.Client {
	options := testkit.default_options()
	options.features = features
	options.services = nil
	return connect(t, "package game\n", options)
}

@(private = "file")
labels_from :: proc(client: ^testkit.Client) -> []string {
	list, _ := testkit.request_result(client, "textDocument/completion", document_params(client, "main.odin"), lsp.Completion_List)
	labels := make([]string, len(list.items), client.allocator)
	for item, i in list.items {
		labels[i] = item.label
	}
	return labels
}

@(private = "file")
titles_from :: proc(client: ^testkit.Client, only: []string) -> []string {
	params := lsp.Code_Action_Params {
		text_document = document_params(client, "main.odin").text_document,
	}
	params.ctx.only = only
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	titles := make([]string, len(actions), client.allocator)
	for action, i in actions {
		titles[i] = action.title
	}
	return titles
}

@(test)
several_features_contribute_completions_even_if_one_fails :: proc(t: ^testing.T) {
	client := connect_providers(t, {
		{completion = {complete_members, {"."}}},
		{completion = {fail_to_complete, {"."}}},
		{completion = {complete_imports, {":", "."}}},
	})
	defer testkit.disconnect(client)
	labels := labels_from(client)
	testing.expectf(t, slice.equal(labels, []string{"health", "name", "strings"}), "got %q", labels)

	options := client.capabilities.completion_provider.?
	testing.expectf(t, slice.equal(options.trigger_characters, []string{".", ":"}), "got %q", options.trigger_characters)
	testing.expect(t, !options.resolve_provider)
}

@(test)
several_features_contribute_code_actions_even_if_one_fails :: proc(t: ^testing.T) {
	client := connect_providers(t, {
		{code_actions = {fail_to_offer, {lsp.QUICK_FIX}}},
		{code_actions = {offer_fix, {lsp.QUICK_FIX}}},
		{code_actions = {offer_refactoring, {lsp.REFACTOR_REWRITE, lsp.QUICK_FIX}}},
	})
	defer testkit.disconnect(client)
	all := titles_from(client, nil)
	testing.expectf(t, slice.equal(all, []string{"Import strings", "Invert if"}), "got %q", all)
	refactorings := titles_from(client, {lsp.REFACTOR})
	testing.expectf(t, slice.equal(refactorings, []string{"Invert if"}), "got %q", refactorings)

	options := client.capabilities.code_action_provider.?
	testing.expectf(t, slice.equal(options.code_action_kinds, []string{lsp.QUICK_FIX, lsp.REFACTOR_REWRITE}), "got %q", options.code_action_kinds)
}

@(test)
a_shared_request_fails_only_when_every_provider_fails :: proc(t: ^testing.T) {
	client := connect_providers(t, {{completion = {fail_to_complete, nil}, code_actions = {fail_to_offer, nil}}})
	defer testkit.disconnect(client)
	expect_error(client, testkit.send_request(client, "textDocument/completion", document_params(client, "main.odin")), .Request_Failed)
	expect_error(client, testkit.send_request(client, "textDocument/codeAction", document_params(client, "main.odin")), .Request_Failed)
}

@(test)
endless_completions_are_cut_and_marked_incomplete :: proc(t: ^testing.T) {
	client := connect_providers(t, {{completion = {complete_everything, nil}}})
	defer testkit.disconnect(client)
	list, _ := testkit.request_result(client, "textDocument/completion", document_params(client, "main.odin"), lsp.Completion_List)
	testing.expect(t, list.is_incomplete)
	testing.expect_value(t, len(list.items), lsp.MAX_COMPLETIONS)
	testing.expect_value(t, list.items[0].label, "item00001")
}

@(test)
two_owners_of_one_method_are_refused :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	resolve :: proc(ctx: ^request.Context, params: lsp.Completion_Item) -> lsp.Completion_Item {
		return params
	}
	complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
		return {}
	}
	once := request.Feature {
		methods = {request.method("completionItem/resolve", resolve)},
	}
	providers, problem := request.collect_providers({once, {completion = {complete_members, nil}}})
	testing.expect_value(t, problem, "")
	capabilities: lsp.Server_Capabilities
	request.advertise(providers, &capabilities, nil)
	testing.expect(t, capabilities.completion_provider.?.resolve_provider)

	_, problem = request.collect_providers({once, once})
	testing.expect_value(t, problem, "two features register completionItem/resolve")
	_, problem = request.collect_providers({{methods = {request.method("textDocument/completion", complete)}}})
	testing.expect(t, strings.contains(problem, "register a provider"), problem)
}
