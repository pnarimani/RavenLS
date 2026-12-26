package testkit

import "../../src/lsp"
import "../../src/text"
import "../../src/workspace"
import "core:strings"

open_document :: proc(client: ^Client, path, code: string) {
	context.allocator = client.allocator
	client.documents[strings.clone(path)] = {1, strings.clone(code)}
	notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{uri_in(client, path), "odin", 1, code}})
}

close_document :: proc(client: ^Client, path: string) {
	delete_key(&client.documents, path)
	notify(client, "textDocument/didClose", lsp.Text_Document_Params{{uri_in(client, path)}})
}

save_document :: proc(client: ^Client, path: string) {
	write_file(client.directory, path, client.documents[path].text)
	notify(client, "textDocument/didSave", lsp.Text_Document_Params{{uri_in(client, path)}})
}

change_document :: proc(client: ^Client, path, code: string) {
	context.allocator = client.allocator
	document := client.documents[path]
	old_code := document.text
	start := strings.prefix_length(old_code, code)
	end_old, end_new := len(old_code), len(code)
	for end_old > start && end_new > start && old_code[end_old - 1] == code[end_new - 1] {
		end_old -= 1
		end_new -= 1
	}
	for start > 0 && !is_position(old_code, start) {
		start -= 1
	}
	for end_old < len(old_code) && !is_position(old_code, end_old) {
		end_old += 1
		end_new += 1
	}

	lines := text.line_starts(old_code)
	change := lsp.Content_Change {
		range = text.range_at(old_code, lines, start, end_old, client.encoding),
		text  = code[start:end_new],
	}
	client.documents[path] = {document.version + 1, strings.clone(code)}
	notify(client, "textDocument/didChange", lsp.Did_Change_Params{{uri_in(client, path), document.version + 1}, {change}})
}

change_on_disk :: proc(client: ^Client, path, code: string) {
	context.allocator = client.allocator
	write_file(client.directory, path, code)
	tell_changed_on_disk(client, path)
}

tell_changed_on_disk :: proc(client: ^Client, path: string) {
	events := []lsp.File_Event{{uri_in(client, path), .Changed}}
	notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})
}

change_folders :: proc(client: ^Client, added: []string = nil, removed: []string = nil) {
	params: lsp.Did_Change_Workspace_Folders_Params
	params.event = {folders_at(client, added), folders_at(client, removed)}
	notify(client, "workspace/didChangeWorkspaceFolders", params)
}

@(private = "file")
folders_at :: proc(client: ^Client, paths: []string) -> []lsp.Workspace_Folder {
	folders := make([]lsp.Workspace_Folder, len(paths), client.allocator)
	for path, i in paths {
		folders[i] = {uri_in(client, path), path}
	}
	return folders
}

type_in_editor :: proc(client: ^Client, diff: string, loc := #caller_location) {
	context.allocator = client.allocator
	change, problem := parse_diff(diff)
	if problem != "" {
		report(client.t, loc, "the diff is malformed: %s", problem)
		return
	}
	for file in change.before {
		if document, is_open := client.documents[file.path]; is_open && document.text != file.source.text {
			report(client.t, loc, "the editor holds different code than the diff expects:\n%s", document.text)
			return
		}
		if file.path not_in client.documents {
			open_document(client, file.path, file.source.text)
		}
	}
	for file in change.after {
		if file.path not_in client.documents {
			open_document(client, file.path, "")
		}
		if client.documents[file.path].text != file.source.text {
			change_document(client, file.path, file.source.text)
		}
	}
}

document_path :: proc(client: ^Client, uri: string) -> string {
	path, _ := workspace.path_from_uri(uri, client.allocator)
	inside := strings.trim_prefix(path, client.directory)
	if len(inside) == len(path) {
		return slashed(path, client.allocator)
	}
	return slashed(strings.trim_left(inside, `/\`), client.allocator)
}

code_at :: proc(client: ^Client, path: string) -> string {
	if document, is_open := client.documents[path]; is_open {
		return document.text
	}
	return read_file(client.directory, path)
}

@(private = "file")
is_position :: proc(code: string, offset: int) -> bool {
	if offset == len(code) {
		return true
	}
	splits_line_break := offset > 0 && code[offset] == '\n' && code[offset - 1] == '\r'
	return code[offset] & 0xc0 != 0x80 && !splits_line_break
}
