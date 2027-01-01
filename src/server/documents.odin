package server

import "../lsp"
import "../files"
import "../syntax"
import "../tasks"
import "../text"
import "../trace"
import "../workspace"
import "core:slice"
import "core:strings"

@(private)
Tab :: struct {
	uri:     string,
	version: int,
	buffer:  text.Buffer,
}

@(private)
Document :: struct {
	path:            string,
	tabs:            [dynamic]Tab,
	file:            ^syntax.File,
	tree_size:       int,
	is_parse_queued: bool,
}

@(private)
open_document :: proc(server: ^Server, item: lsp.Text_Document_Item) {
	trace.zone("server: open document", item.uri)
	path := path_of_uri(server, item.uri, context.temp_allocator)
	document, is_open := server.state.documents[path]
	if !is_open {
		document = new(Document)
		document.path = strings.clone(path)
		document.tabs = make([dynamic]Tab)
		server.state.documents[document.path] = document
		load_later(&server.state, path)
	}
	if index, is_known := find_tab(document, item.uri); is_known {
		bring_to_front(document, index)
	} else {
		append(&document.tabs, Tab{uri = strings.clone(item.uri)})
	}
	tab := front_tab(document)
	tab.version = item.version
	text.set_content(&tab.buffer, item.text)
	content_changed(server, document)
}

@(private)
change_document :: proc(server: ^Server, params: lsp.Did_Change_Params) {
	trace.zone("server: change document", params.text_document.uri)
	document := find_document(server, params.text_document.uri)
	if document == nil {
		return
	}
	if index, is_known := find_tab(document, params.text_document.uri); is_known {
		bring_to_front(document, index)
	}
	tab := front_tab(document)
	buffer := &tab.buffer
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
	tab.version = params.text_document.version
	content_changed(server, document)
}

@(private)
close_document :: proc(server: ^Server, uri: string) {
	trace.zone("server: close document", uri)
	document := find_document(server, uri)
	if document == nil {
		return
	}
	index, is_known := find_tab(document, uri)
	if !is_known {
		index = len(document.tabs) - 1
	}
	destroy_tab(document.tabs[index])
	ordered_remove(&document.tabs, index)
	if len(document.tabs) > 0 {
		content_changed(server, document)
		return
	}
	cancel_stale(&server.running, document.path)
	if waiting, is_dirty := slice.linear_search(server.intake.dirty[:], document); is_dirty {
		ordered_remove(&server.intake.dirty, waiting)
	}
	delete_key(&server.state.documents, document.path)
	closed := files.close_document(server.state.root, document.path)
	files.release(server.state.root)
	server.state.root = closed
	drop_view(&server.state)
	report_from_client(server, document.path)
	destroy_document(document)
}

@(private)
flush_documents :: proc(server: ^Server) {
	for document in server.intake.dirty {
		opened := files.open_document(server.state.root, current_file(server, document))
		files.release(server.state.root)
		server.state.root = opened
	}
	clear(&server.intake.dirty)
}

@(private)
destroy_document :: proc(document: ^Document) {
	if document.file != nil {
		syntax.release(document.file)
	}
	for tab in document.tabs {
		destroy_tab(tab)
	}
	delete(document.tabs)
	delete(document.path)
	free(document)
}

@(private = "file")
destroy_tab :: proc(tab: Tab) {
	tab := tab
	text.destroy_buffer(&tab.buffer)
	delete(tab.uri)
}

@(private = "file")
front_tab :: proc(document: ^Document) -> ^Tab {
	return &document.tabs[len(document.tabs) - 1]
}

@(private = "file")
bring_to_front :: proc(document: ^Document, index: int) {
	if index < len(document.tabs) - 1 {
		tab := document.tabs[index]
		ordered_remove(&document.tabs, index)
		append(&document.tabs, tab)
	}
}

@(private = "file")
find_tab :: proc(document: ^Document, uri: string) -> (index: int, ok: bool) {
	for tab, i in document.tabs {
		if tab.uri == uri {
			return i, true
		}
	}
	return
}

@(private)
current_file :: proc(server: ^Server, document: ^Document) -> ^syntax.File {
	if document.file == nil {
		tab := front_tab(document)
		document.file = syntax.create_from_buffer(&server.trees, document.path, tab.version, tab.buffer, tab.uri, document.tree_size)
	}
	return document.file
}

@(private)
parse_ahead :: proc(server: ^Server) {
	for _, document in server.state.documents {
		if document.is_parse_queued {
			continue
		}
		trace.zone("server: parse ahead", document.path)
		document.is_parse_queued = true
		file := syntax.retain(current_file(server, document))
		tasks.submit(&server.workers, .Interactive, parse_if_still_needed, file)
		tell_document_changed(server, file)
	}
}

@(private = "file")
parse_if_still_needed :: proc(data: rawptr) {
	trace.zone("server: parse if still needed")
	file := (^syntax.File)(data)
	if syntax.is_shared(file) {
		_ = syntax.tree(file)
	}
	syntax.release(file)
}

@(private)
find_exact_document :: proc(server: ^Server, uri: string) -> ^Document {
	for _, document in server.state.documents {
		if _, is_known := find_tab(document, uri); is_known {
			return document
		}
	}
	return nil
}

@(private)
find_document :: proc(server: ^Server, uri: string) -> ^Document {
	if document := find_exact_document(server, uri); document != nil {
		return document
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
		if size := syntax.parsed_size(document.file); size > 0 {
			document.tree_size = size
		}
		syntax.release(document.file)
		document.file = nil
	}
	document.is_parse_queued = false
	if !slice.contains(server.intake.dirty[:], document) {
		append(&server.intake.dirty, document)
	}
	drop_view(&server.state)
}
