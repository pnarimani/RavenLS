package rename

import "../../index"
import "../../lsp"
import "../../refactor"
import "../../request"
import "../../snapshot"
import "../../syntax"
import "../../usages"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.rename_provider = lsp.Rename_Options{prepare_provider = true}
	},
}

@(private = "file")
SMALL_SEARCH_FILES :: 16

@(private = "file")
SMALL_SEARCH_TEXT :: 512 << 10

@(private)
METHODS := []request.Method {
	request.method("textDocument/prepareRename", prepare_rename, follows = .Branch),
	request.method("textDocument/rename", rename, stale = .Cancel_For_Any_Document, speed = .Large, follows = .Branch),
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
	if subject.reach != .File && !(request.need_verified(ctx) && request.need_index(ctx)) {
		return nil
	}
	if !is_small_search(&search, &subject, params.new_name) && !request.take_turn(ctx) {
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

@(private = "file")
is_small_search :: proc(search: ^usages.Search, subject: ^usages.Subject, new_name: string) -> bool {
	if subject.reach == .File {
		return true
	}
	settings := search.view.settings
	if subject.kind != .Parameter || len(settings.excluded) > 0 || len(usages.code_outside(search, .Collections)) > 0 {
		return false
	}
	Mentions :: struct {
		word:        string,
		files, text: int,
	}
	mentions: Mentions
	for word in ([]string{subject.name, new_name}) {
		mentions.word = word
		for path in usages.candidates(search, subject, word) {
			snapshot.visit_file(search.files, path, &mentions, proc(file: ^syntax.File, mentions: ^Mentions) {
				if index.has_word(file.text, mentions.word) {
					mentions.files += 1
					mentions.text += len(file.text)
				}
			})
			if request.is_cancelled(search.ctx) || mentions.files > SMALL_SEARCH_FILES || mentions.text > SMALL_SEARCH_TEXT {
				return false
			}
		}
	}
	return true
}
