package server

import "../lsp"
import "../syntax"
import "../tasks"
import "../text"
import "../workspace"
import "core:strings"

@(private)
Document :: struct {
	path:            string,
	uri:             string,
	version:         int,
	buffer:          text.Buffer,
	file:            ^syntax.File,
	is_parse_queued: bool,
}

@(private)
open_document :: proc(server: ^Server, item: lsp.Text_Document_Item) {
	path := path_of_uri(server, item.uri, context.temp_allocator)
	document, is_open := server.state.documents[path]
	if !is_open {
		document = new(Document)
		document.path = strings.clone(path)
		document.uri = strings.clone(item.uri)
		server.state.documents[document.path] = document
		drop_listings(&server.state)
	}
	document.version = item.version
	text.set_content(&document.buffer, item.text)
	content_changed(server, document)
}

@(private)
change_document :: proc(server: ^Server, params: lsp.Did_Change_Params) {
	document := find_document(server, params.text_document.uri)
	if document == nil {
		return
	}
	buffer := &document.buffer
	for change in params.content_changes {
		range, is_partial := change.range.?
		if !is_partial {
			text.set_content(buffer, change.text)
			continue
		}
		encoding := server.state.client.encoding
		start := text.offset_at(text.content(buffer^), buffer.lines[:], range.start, encoding)
		end := text.offset_at(text.content(buffer^), buffer.lines[:], range.end, encoding)
		text.replace(buffer, start, max(start, end), change.text)
	}
	document.version = params.text_document.version
	content_changed(server, document)
}

@(private)
close_document :: proc(server: ^Server, uri: string) {
	document := find_document(server, uri)
	if document == nil {
		return
	}
	cancel_stale(&server.running, document.path)
	delete_key(&server.state.documents, document.path)
	drop_listings(&server.state)
	drop_view(&server.state)
	tell_file_changed(server, document.path)
	destroy_document(document)
}

@(private)
destroy_document :: proc(document: ^Document) {
	if document.file != nil {
		syntax.release(document.file)
	}
	text.destroy_buffer(&document.buffer)
	delete(document.path)
	delete(document.uri)
	free(document)
}

@(private)
current_file :: proc(server: ^Server, document: ^Document) -> ^syntax.File {
	if document.file == nil {
		document.file = syntax.create_from_buffer(&server.files, document.path, document.version, document.buffer, document.uri)
	}
	return document.file
}

@(private)
parse_ahead :: proc(server: ^Server) {
	for _, document in server.state.documents {
		if document.is_parse_queued {
			continue
		}
		document.is_parse_queued = true
		file := syntax.retain(current_file(server, document))
		tasks.submit(&server.workers, .Interactive, parse_if_still_needed, file)
		tell_document_changed(server, file)
	}
}

@(private = "file")
parse_if_still_needed :: proc(data: rawptr) {
	file := (^syntax.File)(data)
	if syntax.is_shared(file) {
		_ = syntax.tree(file)
	}
	syntax.release(file)
}

@(private)
find_document :: proc(server: ^Server, uri: string) -> ^Document {
	for _, document in server.state.documents {
		if document.uri == uri {
			return document
		}
	}
	path, is_file := workspace.path_from_uri(uri, context.temp_allocator)
	return server.state.documents[workspace.canonical_path(path, context.temp_allocator) if is_file else path]
}

@(private)
path_of_uri :: proc(server: ^Server, uri: string, allocator := context.allocator) -> string {
	if document := find_document(server, uri); document != nil {
		return strings.clone(document.path, allocator)
	}
	path, is_file := workspace.path_from_uri(uri, context.temp_allocator)
	return workspace.canonical_path(path, allocator) if is_file else strings.clone(path, allocator)
}

@(private = "file")
content_changed :: proc(server: ^Server, document: ^Document) {
	cancel_stale(&server.running, document.path)
	if document.file != nil {
		syntax.release(document.file)
		document.file = nil
	}
	document.is_parse_queued = false
	drop_view(&server.state)
}
