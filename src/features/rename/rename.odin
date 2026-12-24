package rename

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../usages"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.rename_provider = lsp.Rename_Options{prepare_provider = true}
	},
}

@(private)
METHODS := []request.Method {
	request.method("textDocument/prepareRename", prepare_rename),
	request.method("textDocument/rename", rename, stale = .Cancel_For_Any_Document),
}

@(private)
prepare_rename :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Prepared_Rename) {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	offset := request.offset_at(ctx, params.position)
	subject, start, end, reason := subject_to_rename(&search, ctx.file, offset)
	if reason != "" {
		request.fail(ctx, .Request_Failed, reason)
		return nil
	}
	return lsp.Prepared_Rename{request.range_of(ctx, ctx.file, start, end), subject.name}
}

@(private)
rename :: proc(ctx: ^request.Context, params: lsp.Rename_Params) -> Maybe(lsp.Workspace_Edit) {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	offset := request.offset_at(ctx, params.position)
	subject, _, _, reason := subject_to_rename(&search, ctx.file, offset)
	if reason == "" {
		reason = problem_with_name(params.new_name, &subject)
	}
	if reason != "" {
		request.fail(ctx, .Request_Failed, reason)
		return nil
	}
	if params.new_name == subject.name {
		return lsp.Workspace_Edit{}
	}
	if subject.reach != .File && !request.take_turn(ctx) {
		return nil
	}
	plan := make_plan(&search, &subject, params.new_name)
	if plan.reason == "" && !request.is_cancelled(ctx) {
		check_other_targets(&plan)
	}
	if plan.reason == "" && !request.is_cancelled(ctx) {
		check_names(&plan)
	}
	if plan.reason == "" && !request.is_cancelled(ctx) {
		check_result(&plan)
	}
	if plan.reason != "" {
		request.fail(ctx, .Request_Failed, plan.reason)
		return nil
	}
	return refactor.workspace_edit(ctx, &plan)
}
