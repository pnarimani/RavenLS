package unit_tests

import "../../src/lsp"
import "../../src/request"
import "../../src/workspace"
import "../testkit"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:thread"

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
	return connect_providers_to(t, "package game\n", features)
}

connect_providers_to :: proc(t: ^testing.T, source: string, features: []request.Feature) -> ^testkit.Client {
	options := testkit.default_options()
	options.features = features
	options.services = nil
	return connect(t, source, options)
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
		{completion = {complete = complete_members, trigger_characters = {"."}}},
		{completion = {complete = fail_to_complete, trigger_characters = {"."}}},
		{completion = {complete = complete_imports, trigger_characters = {":", "."}}},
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
		{code_actions = {offer = fail_to_offer, kinds = {lsp.QUICK_FIX}}},
		{code_actions = {offer = offer_fix, kinds = {lsp.QUICK_FIX}}},
		{code_actions = {offer = offer_refactoring, kinds = {lsp.REFACTOR_REWRITE, lsp.QUICK_FIX}}},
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
	client := connect_providers(t, {{completion = {complete = fail_to_complete}, code_actions = {offer = fail_to_offer}}})
	defer testkit.disconnect(client)
	expect_error(client, testkit.send_request(client, "textDocument/completion", document_params(client, "main.odin")), .Request_Failed)
	expect_error(client, testkit.send_request(client, "textDocument/codeAction", document_params(client, "main.odin")), .Request_Failed)
}

@(test)
endless_completions_are_cut_and_marked_incomplete :: proc(t: ^testing.T) {
	client := connect_providers(t, {{completion = {complete = complete_everything}}})
	defer testkit.disconnect(client)
	list, _ := testkit.request_result(client, "textDocument/completion", document_params(client, "main.odin"), lsp.Completion_List)
	testing.expect(t, list.is_incomplete)
	testing.expect_value(t, len(list.items), lsp.MAX_COMPLETIONS)
	testing.expect_value(t, list.items[0].label, "item00001")
}

@(private = "file")
Greeting :: struct {
	name: string,
}

@(private = "file")
greet :: proc(ctx: ^request.Context, params: Greeting) -> string {
	return strings.concatenate({"hello ", params.name})
}

@(private = "file")
run_command :: proc(client: ^testkit.Client, name: string, argument: string) -> i64 {
	arguments := make([]json.Value, 1, client.allocator)
	object := make(json.Object, client.allocator)
	object["name"] = json.String(argument)
	arguments[0] = object
	return testkit.send_request(client, "workspace/executeCommand", lsp.Execute_Command_Params{name, arguments})
}

@(test)
a_command_of_a_feature_is_advertised_and_run_with_its_argument :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect_providers(t, {
		{commands = {request.command("test.greet", greet)}},
		{commands = {request.command("test.again", greet)}},
	})
	defer testkit.disconnect(client)
	options, is_advertised := client.capabilities.execute_command_provider.?
	testing.expectf(t, is_advertised && slice.equal(options.commands, []string{"test.again", "test.greet"}), "got %q", options.commands)

	answer, _ := testkit.wait_for_answer(client, run_command(client, "test.greet", "you"))
	testing.expect_value(t, string(answer.result), `"hello you"`)
	expect_error(client, run_command(client, "test.unknown", "you"), .Invalid_Params)
}

@(test)
a_server_without_commands_advertises_none :: proc(t: ^testing.T) {
	client := connect_providers(t, {{completion = {complete = complete_members}}})
	defer testkit.disconnect(client)
	_, is_advertised := client.capabilities.execute_command_provider.?
	testing.expect(t, !is_advertised)
	expect_error(client, run_command(client, "test.greet", "you"), .Method_Not_Found)
}

@(private = "file")
add_target :: proc(ctx: ^request.Context, params: Greeting) -> Maybe(bool) {
	root := ctx.view.settings.roots[0]
	path, _ := os.join_path({root, workspace.CONFIG_NAME}, context.temp_allocator)
	_ = os.write_entire_file(path, fmt.tprintf(`{{"target": "%s"}}`, params.name))
	request.report_change(ctx, path)
	return nil
}

@(private = "file")
read_target :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	return fmt.aprintf("%v", ctx.view.settings.target)
}

@(test)
a_file_that_a_command_reports_as_changed_applies_at_once :: proc(t: ^testing.T) {
	client := connect_providers(t, {{commands = {request.command("test.target", add_target)}, methods = {request.method("test/target", read_target)}}})
	defer testkit.disconnect(client)
	answer, _ := testkit.wait_for_answer(client, run_command(client, "test.target", "freestanding_wasm32"))
	testing.expect_value(t, answer.error, "")
	target, _ := testkit.request_result(client, "test/target", document_params(client, "main.odin"), string)
	testing.expectf(t, strings.contains(target, "wasm32"), "got %s", target)
}

@(test)
two_owners_of_one_command_are_refused :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	once := request.Feature {
		commands = {request.command("test.greet", greet)},
	}
	_, problem := request.collect_providers({once, once})
	testing.expect_value(t, problem, "two features register the command test.greet")
}

@(test)
two_owners_of_one_method_are_refused :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
		return {}
	}
	hover :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Hover) {
		return nil
	}
	once := request.Feature {
		methods = {request.method("textDocument/hover", hover)},
	}
	_, problem := request.collect_providers({once, {completion = {complete = complete_members}}})
	testing.expect_value(t, problem, "")
	_, problem = request.collect_providers({once, once})
	testing.expect_value(t, problem, "two features register textDocument/hover")
	for name in ([]string{"textDocument/completion", "completionItem/resolve", "textDocument/codeAction", "codeAction/resolve"}) {
		method := request.method("", complete)
		method.name = name
		_, problem = request.collect_providers({{methods = {method}}})
		testing.expectf(t, strings.contains(problem, "register a provider"), "%s: %q", name, problem)
	}
}

@(private = "file")
complete_with_notes :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	list := items_of("plain", "noted")
	list.items[1].data = json.String("a note")
	return list
}

@(private = "file")
complete_with_numbers :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	list := items_of("numbered")
	list.items[0].data = json.Integer(7)
	return list
}

@(private = "file")
explain_note :: proc(ctx: ^request.Context, item: lsp.Completion_Item) -> lsp.Completion_Item {
	item := item
	item.detail = fmt.aprintf("%snote: %v", item.detail, item.data)
	return item
}

@(private = "file")
explain_number :: proc(ctx: ^request.Context, item: lsp.Completion_Item) -> lsp.Completion_Item {
	item := item
	item.detail = fmt.aprintf("%snumber: %v", item.detail, item.data)
	return item
}

@(private = "file")
offer_lazily :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	return slice.clone([]lsp.Code_Action{{title = "Expensive", kind = lsp.REFACTOR, data = json.String("later")}})
}

@(private = "file")
finish_action :: proc(ctx: ^request.Context, action: lsp.Code_Action) -> lsp.Code_Action {
	action := action
	action.command = lsp.Command{title = fmt.aprint(action.data), command = "test"}
	return action
}

@(test)
completions_are_resolved_by_the_provider_that_made_them :: proc(t: ^testing.T) {
	client := connect_providers(t, {
		{completion = {complete = complete_members}},
		{completion = {complete = complete_with_notes, resolve = explain_note}},
		{completion = {complete = complete_with_numbers, resolve = explain_number}},
	})
	defer testkit.disconnect(client)
	testing.expect(t, client.capabilities.completion_provider.?.resolve_provider)
	list, _ := testkit.request_result(client, "textDocument/completion", document_params(client, "main.odin"), lsp.Completion_List)
	expected := [?]string{"", "", "note: nil", "note: a note", "number: 7"}
	if !testing.expect_value(t, len(list.items), len(expected)) {
		return
	}
	for item, i in list.items {
		resolved, _ := testkit.request_result(client, "completionItem/resolve", item, lsp.Completion_Item)
		testing.expect_value(t, resolved.label, item.label)
		testing.expect_value(t, resolved.detail, expected[i])
		again, _ := testkit.request_result(client, "completionItem/resolve", resolved, lsp.Completion_Item)
		testing.expect_value(t, again.detail, strings.concatenate({expected[i], expected[i]}, context.temp_allocator))
	}
	foreign_item, _ := testkit.request_result(client, "completionItem/resolve", lsp.Completion_Item{label = "unknown", data = json.Integer(3)}, lsp.Completion_Item)
	testing.expect_value(t, foreign_item.label, "unknown")
}

@(test)
code_actions_are_resolved_by_the_provider_that_made_them :: proc(t: ^testing.T) {
	client := connect_providers(t, {{code_actions = {offer = offer_fix}}, {code_actions = {offer = offer_lazily, resolve = finish_action}}})
	defer testkit.disconnect(client)
	testing.expect(t, client.capabilities.code_action_provider.?.resolve_provider)
	actions, _ := testkit.request_result(client, "textDocument/codeAction", lsp.Code_Action_Params{text_document = document_params(client, "main.odin").text_document}, []lsp.Code_Action)
	if !testing.expect_value(t, len(actions), 2) {
		return
	}
	fix, _ := testkit.request_result(client, "codeAction/resolve", actions[0], lsp.Code_Action)
	testing.expect_value(t, fix.title, "Import strings")
	testing.expect(t, fix.command == nil)
	finished, _ := testkit.request_result(client, "codeAction/resolve", actions[1], lsp.Code_Action)
	testing.expect_value(t, finished.command.?.title, "later")
}

@(private = "file")
offer_lazily_with_command :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	command := lsp.Command{"Rename", "test.rename", slice.clone([]json.Value{json.String("here")})}
	return slice.clone([]lsp.Code_Action{{title = "Extract", kind = lsp.REFACTOR, command = command, data = json.String("later")}})
}

@(private = "file")
keep_action :: proc(ctx: ^request.Context, action: lsp.Code_Action) -> lsp.Code_Action {
	return action
}

@(test)
the_command_of_a_lazy_code_action_comes_with_its_resolution :: proc(t: ^testing.T) {
	for resolves_commands in ([]bool{true, false}) {
		options := testkit.default_options()
		options.features = {{code_actions = {offer = offer_lazily_with_command, resolve = keep_action}}}
		options.services = nil
		options.resolves_no_commands = !resolves_commands
		client := connect(t, "package game\n", options)
		defer testkit.disconnect(client)
		actions, _ := testkit.request_result(client, "textDocument/codeAction", lsp.Code_Action_Params{text_document = document_params(client, "main.odin").text_document}, []lsp.Code_Action)
		if !testing.expect_value(t, len(actions), 1) {
			return
		}
		testing.expect_value(t, actions[0].command == nil, resolves_commands)
		resolved, _ := testkit.request_result(client, "codeAction/resolve", actions[0], lsp.Code_Action)
		again, _ := testkit.request_result(client, "codeAction/resolve", resolved, lsp.Code_Action)
		for answer in ([]lsp.Code_Action{resolved, again}) {
			command, has_command := answer.command.?
			if !testing.expect(t, has_command, "the resolved action has no command") {
				continue
			}
			testing.expect_value(t, command.title, "Rename")
			testing.expect_value(t, command.command, "test.rename")
			testing.expect_value(t, len(command.arguments), 1)
		}
	}
}

@(private = "file")
finish_when_cancelled :: proc(ctx: ^request.Context, action: lsp.Code_Action) -> lsp.Code_Action {
	for !request.is_cancelled(ctx) {
		thread.yield()
	}
	return action
}

@(test)
a_change_to_any_document_ends_the_resolving_of_a_code_action :: proc(t: ^testing.T) {
	client := connect_providers(t, {{code_actions = {offer = offer_lazily, resolve = finish_when_cancelled}}})
	defer testkit.disconnect(client)
	testkit.open_document(client, "other.odin", "package game\n")
	actions, _ := testkit.request_result(client, "textDocument/codeAction", lsp.Code_Action_Params{text_document = document_params(client, "main.odin").text_document}, []lsp.Code_Action)
	if !testing.expect_value(t, len(actions), 1) {
		return
	}
	resolving := testkit.send_request(client, "codeAction/resolve", actions[0])
	testkit.change_document(client, "other.odin", "package games\n")
	expect_error(client, resolving, .Content_Modified)
}
