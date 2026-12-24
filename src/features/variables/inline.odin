package variables

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../sema"
import "../../snapshot"
import "../../syntax"
import "../../usages"
import "../../workspace"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:strings"

@(private)
Inlining :: struct {
	plan:        ^refactor.Plan,
	session:     ^sema.Session,
	file:        ^syntax.File,
	found:       ^refactor.Scan,
	path:        []^ast.Node,
	declaration: ^ast.Value_Decl,
	index:       int,
	name:        string,
	target:      sema.Target,
	value:       ^ast.Expr,
	is_local:    bool,
	count:       int,
	problem:     refactor.Reason,
}

@(private)
offer_inline :: proc(ctx: ^request.Context, search: ^usages.Search, start, end: int, actions: ^[dynamic]lsp.Code_Action) {
	found, is_found := inlining_at(search, ctx.file, start, end)
	if !is_found {
		return
	}
	defer syntax.release(found.file)
	plan: refactor.Plan
	refactor.begin(&plan, search)
	found.plan = &plan
	action := lsp.Code_Action {
		title = "Inline variable" if found.declaration.is_mutable else "Inline constant",
		kind  = lsp.REFACTOR_INLINE,
	}
	reason := declaration_problem(&found)
	is_later := reason == nil && !found.is_local && refactor.can_resolve_later(ctx.client)
	switch {
	case reason != nil:
	case is_later:
		action.data = refactor.data_of(ctx, INLINE, start, end)
	case !found.is_local && !is_private_to_file(&found):
		reason = "the editor cannot compute a change of several files later"
	case:
		write_inlining(&found)
		if plan.reason != "" {
			reason = plan.reason
		}
	}
	if problem, failed := reason.?; failed {
		action.disabled = lsp.Disabled_Reason{problem}
	} else if !is_later {
		finish_action(&plan, &action, INLINE, start, end)
	}
	append_action(&plan, actions, action)
}

@(private)
plan_inlining :: proc(plan: ^refactor.Plan, start, end: int) {
	found, is_found := inlining_at(plan.search, plan.search.ctx.file, start, end)
	if !is_found {
		refactor.refuse(plan, "there is nothing to inline here")
		return
	}
	defer syntax.release(found.file)
	found.plan = plan
	if reason, failed := declaration_problem(&found).?; failed {
		refactor.refuse(plan, reason)
		return
	}
	write_inlining(&found)
}

@(private = "file")
inlining_at :: proc(search: ^usages.Search, file: ^syntax.File, start, end: int) -> (found: Inlining, ok: bool) {
	offset, last := refactor.trimmed(file, start, end)
	if start == end {
		offset, last = start, start
	}
	session := usages.session_for(search, file)
	occurrence := sema.occurrence_at(session, file, offset) or_return
	symbol := occurrence.written
	if symbol == nil || symbol.file == nil || symbol.kind != .Variable && symbol.kind != .Constant {
		return
	}
	if start != end && (offset != occurrence.start || last != occurrence.end) {
		return
	}
	site := sema.declaration_of(session, symbol) or_return
	found.target = {site.file.path, site.start}
	found.session = usages.session_for(search, site.file)
	found.path = sema.path_in(found.session, site.file, site.start)
	declared := false
	#reverse for node, i in found.path {
		declaration := node.derived.(^ast.Value_Decl) or_continue
		for name, index in declaration.names {
			if name.pos.offset == site.start {
				found.declaration, found.index, declared = declaration, index, true
				found.name = site.file.text[name.pos.offset:name.end.offset]
			}
		}
		found.path = found.path[:i + 1]
		break
	}
	if !declared {
		return
	}
	found.found = refactor.scan(found.session, site.file, site.start) or_return
	for node in found.path[:len(found.path) - 1] {
		if _, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
			found.is_local = true
		}
	}
	found.file = syntax.retain(site.file)
	return found, true
}

@(private = "file")
declaration_problem :: proc(found: ^Inlining) -> refactor.Reason {
	if !found.is_local && workspace.is_library(found.plan.search.view.settings, os.dir(found.file.path)) {
		return "it is declared in a library"
	}
	declaration := found.declaration
	switch {
	case declaration.is_using:
		return "it is declared with 'using'"
	case len(declaration.values) == 0:
		return "it has no value where it is declared"
	case len(declaration.values) != len(declaration.names):
		return "it is one of several values of one expression"
	}
	found.value = declaration.values[found.index]
	if _, is_undefined := found.value.derived.(^ast.Undef); is_undefined {
		return "it has no value where it is declared"
	}
	for attribute in declaration.attributes {
		for element in attribute.elems {
			name := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				name = pair.field
			}
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && (ident.name == "static" || ident.name == "thread_local") {
				return "it keeps its value between calls"
			}
		}
	}
	if !found.is_local && declaration.is_mutable {
		return "it is a variable of the package, which other code can change"
	}
	if is_declared_for_some_targets(found) {
		return "it is declared for some targets or settings only, and used outside of them"
	}
	for error in usages.syntax_errors(found.plan.search, found.file) {
		if found.found.start <= error.offset && error.offset <= found.found.end {
			return "a syntax error here may hide usages"
		}
	}
	return nil
}

@(private = "file")
is_declared_for_some_targets :: proc(found: ^Inlining) -> bool {
	at := len(found.path) - 2
	if at >= 0 {
		if _, is_block := found.path[at].derived.(^ast.Block_Stmt); is_block {
			at -= 1
		}
	}
	if !found.is_local || at < 0 {
		return false
	}
	if _, is_when := found.path[at].derived.(^ast.When_Stmt); !is_when {
		return false
	}
	start, _ := syntax.extent_of(found.path[at])
	branch_start, branch_end := syntax.extent_of(found.path[at + 1])
	for &name in found.found.names {
		outside := name.start > start && (name.start < branch_start || name.start >= branch_end)
		if outside && !refactor.is_member(&name) && found.file.text[name.start:name.end] == found.name {
			return true
		}
	}
	return false
}

@(private = "file")
is_private_to_file :: proc(found: ^Inlining) -> bool {
	symbol := sema.find_target(found.session, found.target)
	return symbol != nil && symbol.visibility == .File
}

@(private = "file")
is_group :: proc(found: ^Inlining) -> bool {
	#partial switch _ in found.value.derived {
	case ^ast.Ident, ^ast.Selector_Expr:
		names := refactor.names_within(found.found, found.value.pos.offset, found.value.end.offset)
		if len(names) == 0 {
			return false
		}
		written := names[len(names) - 1].written
		return written != nil && written.kind == .Group
	}
	return false
}

@(private = "file")
write_inlining :: proc(found: ^Inlining) {
	value := value_info(found)
	if value.effects.placed != "" {
		refactor.refuse(found.plan, placed_reason(value.effects.placed))
		return
	}
	if value.effects.runs_later != "" {
		refactor.refuse(found.plan, runs_later_reason(value.effects.runs_later))
		return
	}
	if is_group(found) {
		refactor.refuse(found.plan, "its value is a group of procedures, of which the declared type chooses one")
		return
	}
	if unknown, is_unknown := unknown_name(found.found, found.value); is_unknown {
		refactor.refusef(found.plan, "'%s' in its value is unknown", unknown)
		return
	}
	if found.is_local {
		uses := make([dynamic]usages.Usage)
		for &name in found.found.names {
			if name.has_target && name.target == found.target && name.start != found.target.offset && !refactor.is_member(&name) {
				append(&uses, name.usage)
			}
		}
		if reason, failed := local_problem(found, &value, uses[:]).?; failed {
			refactor.refuse(found.plan, reason)
			return
		}
		nodes := make([]^ast.Node, len(uses))
		for usage, i in uses {
			nodes[i] = usage.path[len(usage.path) - 1]
		}
		for &usage in uses {
			write_use(found, &value, &usage, nodes)
			if found.plan.reason != "" {
				return
			}
		}
	} else if !visit_workspace(found, &value) {
		return
	}
	remove_declaration(found)
	append(&found.plan.watched, found.name)
}

@(private = "file")
visit_workspace :: proc(found: ^Inlining, value: ^Value_Info) -> bool {
	plan := found.plan
	search := plan.search
	subject, is_known := usages.subject_at(search, found.file, found.target.offset)
	switch {
	case !is_known:
		refactor.refuse(plan, "it is unknown where it is used")
	case !subject.is_in_workspace:
		refactor.refuse(plan, "it is declared in a library")
	case len(subject.declarations) > 1 || !found.is_local && is_declared_again(found, &subject):
		refactor.refuse(plan, "it has several declarations, for different targets or settings")
	case subject.reach != .File && !request.take_turn(search.ctx):
		return false
	}
	if plan.reason != "" {
		return false
	}
	Visit :: struct {
		found: ^Inlining,
		value: ^Value_Info,
	}
	data := Visit{found, value}
	completed := usages.visit(search, &subject, &data, proc(usage: ^usages.Usage, data: ^Visit) {
		found := data.found
		if found.plan.reason != "" || usage.role == .Declaration {
			return
		}
		found.count += 1
		write_use(found, data.value, usage)
	})
	if !completed || plan.reason != "" {
		return false
	}
	if subject.reach != .File && !search.is_complete {
		refactor.refuse(plan, refactor.INCOMPLETE)
		return false
	}
	if len(search.unresolved) > 0 {
		refactor.refuse(plan, "it may be used where nobody can tell what the name means")
		return false
	}
	refuse_hidden :: proc(usage: ^usages.Usage, found: ^Inlining) {
		refactor.refuse(found.plan, fmt.aprintf("it is also used in %s, which would not be changed", refactor.place_of(found.plan.search, usage.file, usage.start)))
	}
	usages.visit_excluded(search, &subject, found, refuse_hidden)
	usages.visit_collections_outside(search, &subject, found, refuse_hidden)
	return plan.reason == ""
}

@(private = "file")
is_declared_again :: proc(found: ^Inlining, subject: ^usages.Subject) -> bool {
	times := sema.times_declared(found.file, subject.name)
	if subject.reach == .File {
		return times > 1
	}
	search := found.plan.search
	files, _ := snapshot.files_mentioning(search.view, subject.name, context.temp_allocator)
	for candidate in files {
		if candidate.path == found.file.path || os.dir(candidate.path) != subject.directory {
			continue
		}
		if file := usages.file_at(search, candidate.path); file != nil {
			times += sema.times_declared(file, subject.name)
		}
	}
	return times > 1
}

@(private = "file")
remove_declaration :: proc(found: ^Inlining) {
	declaration, file := found.declaration, found.file
	code := file.text
	if count := len(declaration.names); count > 1 {
		index := found.index
		for list in ([][]^ast.Expr{declaration.names, declaration.values}) {
			start := list[index].pos.offset if index < count - 1 else list[index - 1].end.offset
			end := list[index + 1].pos.offset if index < count - 1 else list[index].end.offset
			refactor.replace(found.plan, file, start, end, "")
		}
		return
	}
	start, end := syntax.extent_of(declaration)
	for attribute in declaration.attributes {
		start = min(start, attribute.pos.offset)
	}
	if !found.is_local {
		start = refactor.start_of_documentation(declaration, start)
	}
	if header, is_initial := header_of(found); is_initial {
		for end < header && (code[end] == ';' || code[end] == ' ' || code[end] == '\t') {
			end += 1
		}
		refactor.replace(found.plan, file, start, end, "")
		return
	}
	remove_lines(found.plan, file, start, end)
}

@(private = "file")
header_of :: proc(found: ^Inlining) -> (end: int, is_initial: bool) {
	if len(found.path) < 2 {
		return
	}
	declaration := cast(^ast.Stmt)found.declaration
	#partial switch parent in found.path[len(found.path) - 2].derived {
	case ^ast.If_Stmt:
		return parent.body.pos.offset, parent.init == declaration
	case ^ast.Switch_Stmt:
		return parent.body.pos.offset, parent.init == declaration
	case ^ast.For_Stmt:
		return parent.body.pos.offset, parent.init == declaration
	}
	return
}

@(private = "file")
remove_lines :: proc(plan: ^refactor.Plan, file: ^syntax.File, start, end: int) {
	code := file.text
	line_start := start
	for line_start > 0 && (code[line_start - 1] == ' ' || code[line_start - 1] == '\t') {
		line_start -= 1
	}
	begins_line := line_start == 0 || code[line_start - 1] == '\n'
	after := end
	for after < len(code) && (code[after] == ';' || code[after] == ' ' || code[after] == '\t') {
		after += 1
	}
	if after < len(code) && code[after] == '\r' {
		after += 1
	}
	ends_line := after >= len(code) || code[after] == '\n'
	if !ends_line {
		refactor.replace(plan, file, start, after, "")
		return
	}
	if !begins_line {
		refactor.replace(plan, file, len(strings.trim_right(code[:start], " \t;")), end, "")
		return
	}
	after = min(after + 1, len(code))
	if is_blank_before(code, line_start) {
		switch {
		case is_blank_line(code, after):
			for after < len(code) && code[after] != '\n' {
				after += 1
			}
			after = min(after + 1, len(code))
		case is_closing(code, after):
			line_start -= 1
			for line_start > 0 && code[line_start - 1] != '\n' {
				line_start -= 1
			}
		}
	}
	refactor.replace(plan, file, line_start, after, "")
}

@(private = "file")
is_blank_before :: proc(code: string, line_start: int) -> bool {
	if line_start == 0 {
		return false
	}
	previous := line_start - 1
	for previous > 0 && (code[previous - 1] == ' ' || code[previous - 1] == '\t' || code[previous - 1] == '\r') {
		previous -= 1
	}
	return previous > 0 && code[previous - 1] == '\n'
}

@(private = "file")
is_closing :: proc(code: string, at: int) -> bool {
	for character in transmute([]byte)code[at:] {
		switch character {
		case ' ', '\t':
		case '}':
			return true
		case:
			return false
		}
	}
	return false
}

@(private = "file")
is_blank_line :: proc(code: string, at: int) -> bool {
	for character in transmute([]byte)code[at:] {
		switch character {
		case ' ', '\t', '\r':
		case '\n':
			return true
		case:
			return false
		}
	}
	return false
}
