package snapshot

import "../index"
import "core:strings"

files_mentioning :: proc(view: ^View, name: string, allocator := context.allocator) -> (files: []index.Indexed_File, is_covering: bool) {
	found := make([dynamic]index.Indexed_File, allocator)
	for file in view.open_files {
		if index.has_word(file.text, name) {
			append(&found, index.Indexed_File{path = file.path, is_active = index.is_active(file, view.settings.target), is_generic = strings.index_byte(file.text, '$') >= 0})
		}
	}
	if view.index == nil {
		return found[:], false
	}
	for indexed in index.files_mentioning(view.index, name, context.temp_allocator) {
		if find_open_file(view, indexed.path) == nil {
			append(&found, indexed)
		}
	}
	return found[:], index.covers(view.index, view.root)
}
