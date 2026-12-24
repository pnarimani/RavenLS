package rename

import "../../index"
import "../../lsp"
import "../../request"
import "../../snapshot"
import "../../syntax"
import "../../usages"
import "../../workspace"
import "core:slice"
import "core:strings"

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
	return workspace_edit(ctx, &plan)
}

@(private = "file")
is_small_search :: proc(search: ^usages.Search, subject: ^usages.Subject, new_name: string) -> bool {
	if subject.reach == .File {
		return true
	}
	settings := search.view.settings
	if subject.kind != .Parameter || len(settings.excluded) > 0 || len(workspace.survey_collections_outside(settings, &search.ctx.cancellation)) > 0 {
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

@(private = "file")
workspace_edit :: proc(ctx: ^request.Context, plan: ^Plan) -> (edit: lsp.Workspace_Edit) {
	has_versions := ctx.client.capabilities.workspace.workspace_edit.document_changes
	documents := make([dynamic]lsp.Text_Document_Edit)
	for file in plan.files {
		edits := make([]lsp.Text_Edit, len(file.edits))
		source := usages.file_at(plan.search, file.path)
		for change, i in file.edits {
			edits[i] = {request.range_of(ctx, source, change.start, change.end), change.text}
		}
		uri := strings.clone(source.uri)
		if !has_versions {
			edit.changes[uri] = edits
			continue
		}
		document := lsp.Text_Document_Edit{edits = edits}
		document.text_document.uri = uri
		if open := snapshot.find_open_file(ctx.view, file.path); open != nil {
			document.text_document.version = open.version
		}
		append(&documents, document)
	}
	edit.document_changes = documents[:]
	return
}

@(private)
sort_plan :: proc(plan: ^Plan) {
	slice.sort_by(plan.files[:], proc(a, b: ^File_Edits) -> bool {
		return a.path < b.path
	})
	for file in plan.files {
		slice.stable_sort_by(file.edits[:], proc(a, b: Edit) -> bool {
			return a.start < b.start
		})
		count := 0
		for edit in file.edits {
			if count == 0 || file.edits[count - 1].start != edit.start {
				file.edits[count] = edit
				count += 1
			}
		}
		resize(&file.edits, count)
	}
}
