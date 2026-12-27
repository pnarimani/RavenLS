package testkit

import "../../src/lsp"
import "../../src/request"
import "../../src/text"
import "base:runtime"
import "core:encoding/json"
import "core:slice"
import "core:strings"
import "core:testing"

RENAME_COMMAND :: "ravenls.rename"

expect_rename :: proc(target: Target, to: string, diff: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	change, is_valid := parse_change_or_report(t, diff, loc)
	if !is_valid {
		return
	}
	session, ok := begin_indexed_session(target, change.before, loc)
	defer end_session(session)
	if !ok {
		return
	}
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(t, loc, "the test's code has no cursor <|>")
		return
	}
	params := lsp.Rename_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
		new_name      = to,
	}
	edit, answered := request_result(session.client, "textDocument/rename", params, Maybe(lsp.Workspace_Edit), loc)
	if !answered {
		return
	}
	result := make(map[string]string)
	if apply_workspace_edit(&session, &result, edit.? or_else {}, loc) {
		compare_with_change(&session, change, result, loc)
	}
}

expect_refused_rename :: proc(target: Target, to: string, reason: string, source: string, loc := #caller_location) {
	message := request_refusal(target, "textDocument/rename", to, source, loc)
	expect_reason(tester_of(target), message, reason, loc)
}

expect_no_rename_here :: proc(target: Target, reason: string, source: string, loc := #caller_location) {
	message := request_refusal(target, "textDocument/prepareRename", "", source, loc)
	expect_reason(tester_of(target), message, reason, loc)
}

expect_prepared_rename :: proc(target: Target, name: string, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_indexed_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source
	if len(code.ranges) != 1 || code.ranges[0].label != "ref" {
		report(t, loc, "mark the name that should be renamed with <ref|...|>")
		return
	}
	params := lsp.Text_Document_Position_Params{{uri_in(session.client, session.main.path)}, position_in(session.client, code.text, code.cursor.? or_else 0)}
	prepared, answered := request_result(session.client, "textDocument/prepareRename", params, Maybe(lsp.Prepared_Rename), loc)
	if !answered {
		return
	}
	expected := lsp.Prepared_Rename{{position_in(session.client, code.text, code.ranges[0].start), position_in(session.client, code.text, code.ranges[0].end)}, name}
	if actual, is_prepared := prepared.?; !is_prepared || actual != expected {
		report(t, loc, "expected %v, got %v", expected, prepared)
	}
}

@(private = "file")
request_refusal :: proc(target: Target, method, new_name, source: string, loc: runtime.Source_Code_Location) -> string {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_indexed_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return ""
	}
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(t, loc, "the test's code has no cursor <|>")
		return ""
	}
	params := lsp.Rename_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
		new_name      = new_name,
	}
	message, _ := wait_for_answer(session.client, send_request(session.client, method, params))
	if message.error == "" {
		report(t, loc, "%s should be refused, but is answered with %s", method, string(message.result))
		return ""
	}
	failure: struct {
		message: string,
	}
	lsp.decode(message.error, &failure)
	return failure.message
}

@(private = "file")
expect_reason :: proc(t: ^testing.T, message, reason: string, loc: runtime.Source_Code_Location) {
	if message != "" && !strings.contains(slashed(message, context.temp_allocator), slashed(reason, context.temp_allocator)) {
		report(t, loc, "refused for another reason.\nexpected: %s\nactual: %s", reason, message)
	}
}

expect_quick_fix :: proc(target: Target, title: string, diff: string, is_open := true, solves := "", loc := #caller_location) {
	expect_code_action(target, lsp.QUICK_FIX, title, diff, "", loc, is_open, solves)
}

expect_refused_quick_fix :: proc(target: Target, title, reason, source: string, loc := #caller_location) {
	expect_refused_refactoring(target, title, reason, source, kind = lsp.QUICK_FIX, loc = loc)
}

expect_source_action :: proc(target: Target, kind, title, diff: string, loc := #caller_location) {
	expect_code_action(target, kind, title, diff, "", loc)
}

expect_no_code_action :: proc(target: Target, title: string, source: string, is_open := true, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc, is_open = is_open)
	defer end_session(session)
	if !ok {
		return
	}
	params, has_place := code_action_params(&session, loc)
	if !has_place {
		return
	}
	actions, answered := request_result(session.client, "textDocument/codeAction", params, []lsp.Code_Action, loc)
	for action in actions {
		if answered && action.title == title {
			report(t, loc, "%q should not be offered here:\n%s", title, render_project(session.files))
		}
	}
}

expect_command_fix :: proc(target: Target, title: string, diff: string, solves := "", loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	rooted, _ := strings.replace_all(diff, "$ODIN", fixture_root())
	change, is_valid := parse_change_or_report(t, rooted, loc)
	if !is_valid {
		return
	}
	session, ok := begin_indexed_session(target, without_unsent_files(target, change.before), loc)
	defer end_session(session)
	if !ok || !run_command_fix(&session, title, solves, loc) {
		return
	}
	result := make(map[string]string)
	for file in change.after {
		if file.path not_in session.client.documents {
			result[file.path] = read_file(session.client.directory, file.path)
		}
	}
	compare_with_change(&session, change, result, loc)
}

@(private = "file")
without_unsent_files :: proc(target: Target, files: []Project_File) -> []Project_File {
	if _, is_running := target.(^Client); !is_running {
		return files
	}
	sent := make([dynamic]Project_File)
	for file in files {
		if strings.has_suffix(file.path, ".odin") {
			append(&sent, file)
		}
	}
	return sent[:]
}

expect_offered_fixes :: proc(target: Target, source: string, prefix: string, expected: []string, loc := #caller_location, kind := lsp.QUICK_FIX) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_indexed_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	params, has_place := code_action_params(&session, loc)
	if !has_place {
		return
	}
	params.ctx.only = {kind}
	actions, answered := request_result(session.client, "textDocument/codeAction", params, []lsp.Code_Action, loc)
	offered := make([dynamic]string)
	for action in actions {
		if answered && strings.has_prefix(action.title, prefix) {
			append(&offered, strings.concatenate({"> " if action.is_preferred else "", action.title}))
		}
	}
	if answered && !slice.equal(offered[:], expected) {
		report(t, loc, "expected %q\nactual   %q\n%s", expected, offered[:], render_project(session.files))
	}
}

expect_refactoring :: proc(target: Target, title: string, diff: string, name := "", is_open := true, is_indexed := false, loc := #caller_location) {
	expect_code_action(target, lsp.REFACTOR, title, diff, name, loc, is_open, is_indexed = is_indexed)
}

expect_refused_refactoring :: proc(target: Target, title: string, reason: string, source: string, is_indexed := false, at_once := false, kind := lsp.REFACTOR, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	project := parse_or_report(t, source, loc)
	session: Session
	ok: bool
	if is_indexed {
		session, ok = begin_indexed_session(target, project, loc)
	} else {
		session, ok = begin_session(target, project, loc)
	}
	defer end_session(session)
	if !ok {
		return
	}
	action, is_offered := request_code_action(&session, kind, title, loc)
	if !is_offered {
		return
	}
	if disabled, is_refused := action.disabled.?; is_refused {
		if !strings.contains(slashed(disabled.reason, context.temp_allocator), slashed(reason, context.temp_allocator)) {
			report(t, loc, "%q is refused for another reason.\nexpected: %s\nactual: %s", title, reason, disabled.reason)
		}
		return
	}
	if at_once {
		report(t, loc, "%q should be offered as disabled, because %q", title, reason)
		return
	}
	if action.data != nil {
		answer, _ := wait_for_answer(session.client, send_request(session.client, "codeAction/resolve", action))
		if answer.error != "" {
			expect_reason(t, answer.error, reason, loc)
			return
		}
	}
	report(t, loc, "%q should be refused because %q, but it is offered here:\n%s", title, reason, render_project(session.files))
}

code_after_refactoring :: proc(target: Target, title, source: string, loc := #caller_location) -> string {
	return code_after_code_action(target, lsp.REFACTOR, title, source, loc)
}

code_after_code_action :: proc(target: Target, kind, title, source: string, loc := #caller_location) -> string {
	context.allocator = context.temp_allocator
	session, ok := begin_session(target, parse_or_report(tester_of(target), source, loc), loc)
	defer end_session(session)
	if !ok {
		return ""
	}
	action, is_offered := request_code_action(&session, kind, title, loc)
	edit, has_edit := action.edit.?
	provider, _ := session.client.capabilities.code_action_provider.?
	if is_offered && !has_edit && provider.resolve_provider {
		resolved := request_result(session.client, "codeAction/resolve", action, lsp.Code_Action, loc) or_else action
		edit = resolved.edit.? or_else {}
	}
	result := make(map[string]string)
	if is_offered && apply_workspace_edit(&session, &result, edit, loc) {
		return strings.clone(result[session.main.path])
	}
	return ""
}

@(private = "file")
expect_code_action :: proc(target: Target, kind, title, diff, name: string, loc: runtime.Source_Code_Location, is_open := true, solves := "", is_indexed := false) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	change, is_valid := parse_change_or_report(t, diff, loc)
	if !is_valid {
		return
	}
	session: Session
	ok: bool
	if is_indexed {
		session, ok = begin_indexed_session(target, change.before, loc)
	} else {
		session, ok = begin_session(target, change.before, loc, is_open = is_open)
	}
	defer end_session(session)
	if !ok {
		return
	}
	action, is_offered := request_code_action(&session, kind, title, loc)
	if !is_offered {
		return
	}
	if disabled, is_refused := action.disabled.?; is_refused {
		report(t, loc, "%q is refused: %s", title, disabled.reason)
		return
	}
	if solves != "" && (len(action.diagnostics) != 1 || !strings.contains(action.diagnostics[0].message, solves)) {
		report(t, loc, "%q should solve %q instead of %v", title, solves, action.diagnostics)
	}
	edit, has_edit := action.edit.?
	provider, _ := session.client.capabilities.code_action_provider.?
	if !has_edit && provider.resolve_provider {
		action = request_result(session.client, "codeAction/resolve", action, lsp.Code_Action, loc) or_else action
		edit, has_edit = action.edit.?
	}
	if !has_edit {
		report(t, loc, "%q comes without an edit", title)
		return
	}
	result := make(map[string]string)
	if !apply_workspace_edit(&session, &result, edit, loc) {
		return
	}
	if name != "" && !rename_new_symbol(&session, &result, action, name, loc) {
		return
	}
	compare_with_change(&session, change, result, loc)
}

@(private = "file")
code_action_params :: proc(session: ^Session, loc: runtime.Source_Code_Location) -> (params: lsp.Code_Action_Params, ok: bool) {
	source := session.main.source
	start, end, has_selection := selection_in(source)
	if !has_selection {
		cursor, has_cursor := source.cursor.?
		if !has_cursor {
			report(session.client.t, loc, "the test's code has neither a cursor <|> nor a selection <sel|...|>")
			return
		}
		start, end = cursor, cursor
	}
	params = {
		text_document = {uri_in(session.client, session.main.path)},
		range         = {position_in(session.client, source.text, start), position_in(session.client, source.text, end)},
	}
	params.ctx.diagnostics = session.client.diagnostics[session.main.path].items
	if session.client.probes_warnings {
		params.ctx.diagnostics = request_result(session.client, "test/coroutineWarnings", lsp.Text_Document_Position_Params{text_document = params.text_document}, []lsp.Diagnostic, loc) or_return
	}
	return params, true
}

@(private = "file")
request_code_action :: proc(session: ^Session, kind, title: string, loc: runtime.Source_Code_Location) -> (action: lsp.Code_Action, ok: bool) {
	params := code_action_params(session, loc) or_return
	params.ctx.only = make([]string, 1)
	params.ctx.only[0] = kind
	actions := request_result(session.client, "textDocument/codeAction", params, []lsp.Code_Action, loc) or_return
	titles := make([dynamic]string)
	for candidate in actions {
		if candidate.title == title {
			if candidate.kind == "" || !request.is_code_action_wanted(candidate.kind, {kind}) {
				report(session.client.t, loc, "%q has the kind %q instead of %q", title, candidate.kind, kind)
				return
			}
			return candidate, true
		}
		append(&titles, candidate.title)
	}
	report(session.client.t, loc, "%q is not offered here:\n%s\noffered: %v", title, render_project(session.files), titles)
	return
}

@(private = "file")
run_command_fix :: proc(session: ^Session, title, solves: string, loc: runtime.Source_Code_Location) -> bool {
	action := request_code_action(session, lsp.QUICK_FIX, title, loc) or_return
	command, has_command := action.command.?
	if _, has_edit := action.edit.?; !has_command || has_edit {
		report(session.client.t, loc, "%q should only run a command, but is %v", title, action)
		return false
	}
	if solves != "" && (len(action.diagnostics) != 1 || !strings.contains(action.diagnostics[0].message, solves)) {
		report(session.client.t, loc, "%q should solve %q instead of %v", title, solves, action.diagnostics)
	}
	params := lsp.Execute_Command_Params{command.command, command.arguments}
	_, answered := request_result(session.client, "workspace/executeCommand", params, json.Value, loc)
	return answered
}

@(private = "file")
rename_new_symbol :: proc(session: ^Session, result: ^map[string]string, action: lsp.Code_Action, name: string, loc: runtime.Source_Code_Location) -> bool {
	client := session.client
	command, has_command := action.command.?
	params: lsp.Rename_Params
	if has_command && command.command == RENAME_COMMAND && len(command.arguments) == 1 {
		argument, _ := json.unparse(command.arguments[0])
		has_command = lsp.decode(argument, &params)
	} else {
		has_command = false
	}
	if !has_command {
		report(client.t, loc, "%q must end with the command %s and one argument {{textDocument, position}} to be given the name %q", action.title, RENAME_COMMAND, name)
		return false
	}
	for path, code in result {
		if path not_in client.documents {
			open_document(client, path, code_at(client, path))
		}
		change_document(client, path, code)
	}
	params.new_name = name
	edit := request_result(client, "textDocument/rename", params, lsp.Workspace_Edit, loc) or_return
	return apply_workspace_edit(session, result, edit, loc)
}

@(private = "file")
apply_workspace_edit :: proc(session: ^Session, result: ^map[string]string, edit: lsp.Workspace_Edit, loc: runtime.Source_Code_Location) -> bool {
	for uri, edits in edit.changes {
		apply_or_report(session, result, document_path(session.client, uri), edits, loc) or_return
	}
	for document in edit.document_changes {
		apply_or_report(session, result, document_path(session.client, document.text_document.uri), document.edits, loc) or_return
	}
	return true
}

@(private)
apply_or_report :: proc(session: ^Session, result: ^map[string]string, path: string, edits: []lsp.Text_Edit, loc: runtime.Source_Code_Location) -> bool {
	old_code := result[path] or_else code_at(session.client, path)
	new_code, ok := text.apply_edits(old_code, edits, session.client.encoding)
	if !ok {
		report(session.client.t, loc, "the edits of %s overlap: %v", path, edits)
		return false
	}
	result[path] = new_code
	return true
}

@(private)
compare_with_change :: proc(session: ^Session, change: Change, result: map[string]string, loc: runtime.Source_Code_Location) {
	actual := make([dynamic]Project_File)
	for file in change.before {
		append(&actual, Project_File{file.path, {text = result[file.path] or_else file.source.text}})
	}
	for path, code in result {
		if _, known := find_file(actual[:], path); !known {
			append(&actual, Project_File{path, {text = code}})
		}
	}
	matches := len(actual) == len(change.after)
	for file in actual {
		expected, is_expected := find_file(change.after, file.path)
		matches &&= is_expected && expected.source.text == file.source.text
	}
	if !matches {
		report(
			session.client.t,
			loc,
			"the change is different.\n--- expected\n%s\n--- actual\n%s",
			render_diff(change.before, change.after),
			render_diff(change.before, actual[:]),
		)
	}
}
