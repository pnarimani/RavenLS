package rename

import "../../arenas"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
INCOMPLETE :: "the workspace is still being indexed, so usages may be missing. Try again in a moment"

@(private)
Edit :: struct {
	start, end: int,
	text:       string,
	name_at:    int,
}

@(private)
File_Edits :: struct {
	path:  string,
	edits: [dynamic]Edit,
}

@(private)
Plan :: struct {
	search:   ^usages.Search,
	subject:  ^usages.Subject,
	declared: [dynamic]sema.Target,
	new_name: string,
	files:    [dynamic]^File_Edits,
	by_path:  map[string]^File_Edits,
	reason:   string,
}

@(private)
refuse :: proc(plan: ^Plan, reason: string) {
	if plan.reason == "" {
		plan.reason = reason
	}
}

@(private)
make_plan :: proc(search: ^usages.Search, subject: ^usages.Subject, new_name: string) -> (plan: Plan) {
	plan = {
		search   = search,
		subject  = subject,
		declared = slice.to_dynamic(subject.declarations),
		new_name = new_name,
		files    = make([dynamic]^File_Edits),
		by_path  = make(map[string]^File_Edits),
	}
	if !usages.visit(search, subject, &plan, plan_edit) || plan.reason != "" {
		return
	}
	if !search.is_complete && subject.reach != .File {
		refuse(&plan, INCOMPLETE)
		return
	}
	usages.visit_excluded(search, subject, &plan, refuse_excluded)
	usages.visit_collections_outside(search, subject, &plan, refuse_outside)
	if plan.reason != "" {
		return
	}
	if len(search.unresolved) > 0 {
		place := search.unresolved[0]
		file := usages.file_at(search, place.path)
		refuse_unknown(&plan, file, place.offset, place.reason)
		return
	}
	check_syntax(&plan)
	sort_plan(&plan)
	return
}

@(private = "file")
refuse_unknown :: proc(plan: ^Plan, file: ^syntax.File, offset: int, reason: string) {
	refuse(plan, fmt.aprintf("it is unknown whether %q in %s is this one: %s", plan.subject.name, place_of(plan.search, file, offset), reason))
}

@(private = "file")
refuse_excluded :: proc(usage: ^usages.Usage, plan: ^Plan) {
	refuse(plan, fmt.aprintf("%q is used in %s, in a folder that the project excludes", plan.subject.name, place_of(plan.search, usage.file, usage.start)))
}

@(private = "file")
refuse_outside :: proc(usage: ^usages.Usage, plan: ^Plan) {
	refuse(plan, fmt.aprintf("%q is used in %s, in a collection outside of the workspace", plan.subject.name, place_of(plan.search, usage.file, usage.start)))
}

@(private = "file")
plan_edit :: proc(usage: ^usages.Usage, plan: ^Plan) {
	name := plan.subject.name
	edit := Edit{usage.start, usage.end, plan.new_name, 0}
	if usage.role == .Package_Clause {
		add_edit(plan, usage.file, edit)
		return
	}
	if plan.subject.is_package {
		return
	}
	if usage.role != .Import && usage.role != .Declaration && !usages.is_subject(usage.session, usage.written, plan.subject) {
		return
	}
	if node, is_import := import_of(usage); is_import {
		add_edit(plan, usage.file, edit_of_import(usage.file, node, plan.new_name))
		return
	}
	if usage.file.text[usage.start:usage.end] != name {
		return
	}
	if sema.is_in_doubt(usage.session, usage.file, usage.path) {
		refuse_unknown(plan, usage.file, usage.start, usages.reason_for_doubt(usage.path))
		return
	}
	if usage.role == .Declaration {
		if target := (sema.Target{usage.file.path, usage.start}); !slice.contains(plan.declared[:], target) {
			target.path = strings.clone(target.path)
			append(&plan.declared, target)
		}
		link, link_name := sema.link_of(usage.written)
		#partial switch link {
		case .Unknown:
			refuse(plan, fmt.aprintf("the linker knows %q by its name, and %s has no place for a link_name", name, place_of(plan.search, usage.file, usage.start)))
			return
		case .Follows_Name:
			edit.text = fmt.aprintf("@(link_name=%q)%s%s", link_name, separator_before(usage.file.text, usage.start), plan.new_name)
			edit.name_at = len(edit.text) - len(plan.new_name)
		}
	}
	add_edit(plan, usage.file, edit)
}

@(private = "file")
import_of :: proc(usage: ^usages.Usage) -> (node: ^ast.Import_Decl, ok: bool) {
	if len(usage.path) == 0 {
		return
	}
	return usage.path[len(usage.path) - 1].derived.(^ast.Import_Decl)
}

@(private = "file")
edit_of_import :: proc(file: ^syntax.File, node: ^ast.Import_Decl, new_name: string) -> Edit {
	literal := node.relpath.pos.offset
	path := strings.trim(node.relpath.text, "\"`")
	last := strings.last_index_any(path, "/:")
	if path[last + 1:] == new_name {
		return {node.name.pos.offset, literal, "", 0}
	}
	if node.name.text == "" {
		return {literal, literal, fmt.aprintf("%s ", new_name), 0}
	}
	return {node.name.pos.offset, node.name.pos.offset + len(node.name.text), new_name, 0}
}

@(private = "file")
separator_before :: proc(text: string, offset: int) -> string {
	line_start := strings.last_index_byte(text[:offset], '\n') + 1
	before := text[line_start:offset]
	if strings.trim_space(before) != "" {
		return " "
	}
	line_end := "\r\n" if strings.has_suffix(text[:line_start], "\r\n") else "\n"
	return strings.concatenate({line_end, before})
}

@(private = "file")
add_edit :: proc(plan: ^Plan, file: ^syntax.File, edit: Edit) {
	edits := plan.by_path[file.path]
	if edits == nil {
		edits = new(File_Edits)
		edits.path = strings.clone(file.path)
		edits.edits = make([dynamic]Edit)
		plan.by_path[edits.path] = edits
		append(&plan.files, edits)
	}
	append(&edits.edits, edit)
}

@(private)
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

@(private = "file")
check_syntax :: proc(plan: ^Plan) {
	paths := usages.candidates(plan.search, plan.subject, plan.subject.name)
	for path in paths {
		if request.is_cancelled(plan.search.ctx) {
			return
		}
		file := usages.file_at(plan.search, path)
		if file == nil {
			continue
		}
		for error in usages.syntax_errors(plan.search, file) {
			if plan.subject.reach == .File && !is_near_a_declaration(plan, file, error.offset) {
				continue
			}
			refuse(plan, fmt.aprintf("a syntax error in %s may hide usages: %s", place_of(plan.search, file, min(error.offset, len(file.text))), error.message))
			return
		}
		usages.trim(plan.search, file)
	}
}

@(private = "file")
is_near_a_declaration :: proc(plan: ^Plan, file: ^syntax.File, offset: int) -> bool {
	if plan.subject.standing.relation == .Itself || plan.subject.kind == .Import {
		return true
	}
	for declaration in syntax.tree(file).decls {
		start, end := syntax.extent_of(declaration)
		for target in plan.subject.declarations {
			if start <= target.offset && target.offset <= end && start <= offset && offset <= end {
				return true
			}
		}
	}
	return false
}

@(private)
create_edited_file :: proc(data: rawptr, pool: ^arenas.Pool, path: string) -> ^syntax.File {
	plan := (^Plan)(data)
	edits := plan.by_path[path]
	if edits == nil {
		return nil
	}
	source := usages.file_at(plan.search, path)
	if source == nil {
		return nil
	}
	size := len(source.text)
	for edit in edits.edits {
		size += len(edit.text) - (edit.end - edit.start)
	}
	file, code := syntax.begin_file(pool, path, size, source.uri)
	length, last := 0, 0
	for edit in edits.edits {
		length += copy(code[length:], source.text[last:edit.start])
		length += copy(code[length:], edit.text)
		last = edit.end
	}
	length += copy(code[length:], source.text[last:])
	syntax.finish_file(file, length)
	return file
}

@(private)
is_edited :: proc(data: rawptr, path: string) -> bool {
	return path in (^Plan)(data).by_path
}

@(private)
new_offset :: proc(plan: ^Plan, path: string, offset: int) -> int {
	edits := plan.by_path[path]
	if edits == nil {
		return offset
	}
	moved := offset
	for edit in edits.edits {
		if edit.start == offset {
			return moved + edit.name_at if edit.start != edit.end else moved
		}
		if edit.start > offset {
			break
		}
		moved += len(edit.text) - (edit.end - edit.start)
	}
	return moved
}
