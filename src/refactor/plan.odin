package refactor

import "../arenas"
import "../lsp"
import "../request"
import "../snapshot"
import "../syntax"
import "../usages"
import "../workspace"
import "core:fmt"
import "core:hash/xxhash"
import "core:slice"
import "core:strings"

INCOMPLETE :: "the workspace is still being indexed, so usages may be missing. Try again in a moment"

@(private)
MOVES :: -1

Reason :: Maybe(string)

Edit :: struct {
	start, end: int,
	text:       string,
	name_at:    int,
	moved:      int,
	copies:     []Copy,
	declares:   []Declaring,
	uses:       []Use,
	is_indent:  bool,
}

CHANGED_WHILE_PLANNING :: "a file changed while the rename was prepared"

File_Edits :: struct {
	path:    string,
	edits:   [dynamic]Edit,
	file:    syntax.File_Id,
	content: u64,
}

Plan :: struct {
	search:       ^usages.Search,
	files:        [dynamic]^File_Edits,
	by_path:      map[string]^File_Edits,
	reason:       string,
	declarations: int,
	watched:      [dynamic]string,
	also:         [dynamic]string,
	imports:      [dynamic]^File_Imports,
	inspection:   Inspection,
	is_sorted:    bool,
}

begin :: proc(plan: ^Plan, search: ^usages.Search) {
	plan.search = search
	plan.files = make([dynamic]^File_Edits)
	plan.by_path = make(map[string]^File_Edits)
	plan.watched = make([dynamic]string)
	plan.also = make([dynamic]string)
	plan.imports = make([dynamic]^File_Imports)
}

refuse :: proc(plan: ^Plan, reason: string) {
	if plan.reason == "" {
		plan.reason = reason
	}
}

refusef :: proc(plan: ^Plan, format: string, arguments: ..any) {
	refuse(plan, fmt.aprintf(format, ..arguments))
}

is_cancelled :: proc(plan: ^Plan) -> bool {
	return request.is_cancelled(plan.search.ctx)
}

add_edit :: proc(plan: ^Plan, path: string, edit: Edit) {
	edits := plan.by_path[path]
	if edits == nil {
		edits = new(File_Edits)
		edits.path = strings.clone(path)
		edits.edits = make([dynamic]Edit)
		if source := usages.file_at(plan.search, path); source != nil {
			edits.file = source.id
			edits.content = content_of(source)
		}
		plan.by_path[edits.path] = edits
		append(&plan.files, edits)
	}
	append(&edits.edits, edit)
	plan.is_sorted = false
}

is_as_planned :: proc(plan: ^Plan, file: ^syntax.File) -> bool {
	edits := plan.by_path[file.path]
	if edits == nil || edits.file == file.id || edits.content == content_of(file) {
		return true
	}
	refuse(plan, CHANGED_WHILE_PLANNING)
	return false
}

@(private = "file")
planned_file :: proc(plan: ^Plan, edits: ^File_Edits) -> ^syntax.File {
	file := usages.file_at(plan.search, edits.path)
	if file == nil {
		refuse(plan, CHANGED_WHILE_PLANNING)
		return nil
	}
	return file if is_as_planned(plan, file) else nil
}

@(private = "file")
content_of :: proc(file: ^syntax.File) -> u64 {
	return u64(xxhash.XXH3_64(transmute([]byte)file.text))
}

sort :: proc(plan: ^Plan) {
	add_planned_imports(plan)
	if plan.is_sorted {
		return
	}
	plan.is_sorted = true
	slice.sort_by(plan.files[:], proc(a, b: ^File_Edits) -> bool {
		return a.path < b.path
	})
	for file in plan.files {
		source := planned_file(plan, file)
		length := len(source.text) if source != nil else 0
		slice.stable_sort_by(file.edits[:], proc(a, b: Edit) -> bool {
			return a.start < b.start || a.start == b.start && a.end < b.end
		})
		count, covered, shift := 0, 0, 0
		for edit in file.edits {
			if count > 0 {
				last := file.edits[count - 1]
				if last.start == edit.start && last.end == edit.end && last.text == edit.text {
					continue
				}
			}
			if edit.is_indent && edit.start < covered {
				continue
			}
			if edit.start < covered || edit.start > edit.end || edit.end > length {
				refuse(plan, "two parts of the change would overlap")
				continue
			}
			kept := edit
			kept.moved = edit.start + shift
			shift += len(edit.text) - (edit.end - edit.start)
			covered = max(covered, edit.end)
			file.edits[count] = kept
			count += 1
		}
		resize(&file.edits, count)
	}
}

is_planned :: proc(plan: ^Plan, path: string, start: int) -> bool {
	edits := plan.by_path[path]
	if edits == nil {
		return false
	}
	_, is_found := slice.binary_search_by(edits.edits[:], start, proc(edit: Edit, start: int) -> slice.Ordering {
		return slice.cmp(edit.start, start)
	})
	return is_found
}

new_offset :: proc(plan: ^Plan, path: string, offset: int) -> int {
	edits := plan.by_path[path]
	if edits == nil {
		return offset
	}
	first, _ := slice.binary_search_by(edits.edits[:], offset, proc(edit: Edit, offset: int) -> slice.Ordering {
		return .Greater if edit.start >= offset else .Less
	})
	moved := offset
	if first > 0 {
		last := edits.edits[first - 1]
		moved += last.moved + len(last.text) - last.end
	}
	for edit in edits.edits[first:] {
		if edit.start == offset && edit.name_at >= 0 {
			return moved + edit.name_at
		}
		if edit.start > offset || edit.start == offset && edit.end != edit.start {
			break
		}
		moved += len(edit.text) - (edit.end - edit.start)
	}
	return moved
}

new_text_of :: proc(plan: ^Plan, file: ^syntax.File, allocator := context.allocator) -> string {
	sort(plan)
	edits := plan.by_path[file.path]
	if edits == nil || !is_as_planned(plan, file) {
		return strings.clone(file.text, allocator)
	}
	code := make([]byte, length_after(edits, file.text), allocator)
	return string(code[:write_edited(code, file.text, edits)])
}

@(private = "file")
length_after :: proc(edits: ^File_Edits, source: string) -> (size: int) {
	size = len(source)
	for edit in edits.edits {
		size += len(edit.text) - (edit.end - edit.start)
	}
	return
}

@(private = "file")
write_edited :: proc(code: []byte, source: string, edits: ^File_Edits) -> (length: int) {
	last := 0
	for edit in edits.edits {
		length += copy(code[length:], source[last:edit.start])
		length += copy(code[length:], edit.text)
		last = edit.end
	}
	length += copy(code[length:], source[last:])
	return
}

edited_texts :: proc(plan: ^Plan) -> usages.Edited_Texts {
	sort(plan)
	return {is_edited, create_edited_file, plan}
}

@(private = "file")
create_edited_file :: proc(data: rawptr, pool: ^arenas.Pool, path: string) -> ^syntax.File {
	plan := (^Plan)(data)
	edits := plan.by_path[path]
	if edits == nil {
		return nil
	}
	source := planned_file(plan, edits)
	if source == nil {
		return nil
	}
	file, code := syntax.begin_file(pool, path, length_after(edits, source.text), source.uri)
	syntax.finish_file(file, write_edited(code, source.text, edits))
	return file
}

@(private = "file")
is_edited :: proc(data: rawptr, path: string) -> bool {
	return path in (^Plan)(data).by_path
}

workspace_edit :: proc(ctx: ^request.Context, plan: ^Plan) -> (edit: lsp.Workspace_Edit) {
	sort(plan)
	sources := make([]^syntax.File, len(plan.files))
	for file, i in plan.files {
		sources[i] = planned_file(plan, file)
		if sources[i] == nil {
			request.fail(ctx, .Request_Failed, CHANGED_WHILE_PLANNING)
			return
		}
	}
	has_versions := ctx.client.capabilities.workspace.workspace_edit.document_changes
	documents := make([dynamic]lsp.Text_Document_Edit)
	for file, f in plan.files {
		edits := make([]lsp.Text_Edit, len(file.edits))
		source := sources[f]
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

place_of :: proc(search: ^usages.Search, file: ^syntax.File, offset: int) -> string {
	line := strings.count(file.text[:offset], "\n") + 1
	path := file.path
	for root in search.view.settings.roots {
		if workspace.is_inside(path, root) {
			path = path[len(root) + 1:]
			break
		}
	}
	return fmt.aprintf("%s:%d", path, line)
}
