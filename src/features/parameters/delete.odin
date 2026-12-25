package parameters

import "../../refactor"
import "../../sema"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Deletion :: struct {
	at:   int,
	name: string,
}

@(private = "file")
Removed :: struct {
	value:   ^ast.Expr,
	call:    Found_Call,
	found:   ^refactor.Scan,
	is_kept: bool,
}

@(private = "file")
Statement_Line :: struct {
	call:  Found_Call,
	found: ^refactor.Scan,
	kept:  [dynamic]^ast.Expr,
	named: [dynamic]string,
}

@(private)
uses_of_parameter :: proc(session: ^sema.Session, file: ^syntax.File, procedure: Procedure, at: int) -> (discards: []^ast.Node, problem: int, reason: string) {
	parameter := procedure.parameters[at]
	problem = procedure.name.pos.offset
	if parameter.ident == nil {
		return
	}
	found, is_scanned := refactor.scan(session, file, procedure.name.pos.offset)
	if !is_scanned {
		return nil, problem, "the procedure could not be read"
	}
	named := identifier_of(parameter.ident)
	if named == nil {
		return nil, problem, "the name of the parameter cannot be read"
	}
	declared := named.pos.offset
	start, end := syntax.extent_of(procedure.declaration)
	declaring := make([dynamic]int)
	field_start, field_end := syntax.extent_of(parameter.field)
	if len(parameter.field.names) == 1 && parameter.field.type != nil {
		collect_poly_names(parameter.field.type, &declaring)
	}
	statements := make([dynamic]^ast.Node)
	for &name in found.names {
		if name.start < start || name.start >= end {
			continue
		}
		text := file.text[name.start:name.end]
		if !name.has_target {
			if text == parameter.name && !refactor.is_member(&name) && name.written == nil {
				return nil, name.start, fmt.aprintf("it is unknown whether '%s' is used", parameter.name)
			}
			continue
		}
		is_generic_name := name.target.path == file.path && slice.contains(declaring[:], name.target.offset)
		if is_generic_name && (name.start < field_start || name.start >= field_end) {
			return nil, name.start, fmt.aprintf("'%s' declares '%s', which is used", parameter.name, text)
		}
		if name.target.path != file.path || name.target.offset != declared || name.start == declared {
			continue
		}
		if is_passed_to_itself(found, file, procedure, at, name.path) {
			continue
		}
		if statement, is_discard := discard_of(name.path); is_discard {
			append(&statements, statement)
			continue
		}
		return nil, name.start, fmt.aprintf("'%s' is still used", parameter.name)
	}
	if .Using in parameter.field.flags {
		if offset, is_exposed := exposed_use(session, file, procedure, declared); is_exposed {
			return nil, offset, fmt.aprintf("a name that 'using %s' brings is used", parameter.name)
		}
	}
	for field in procedure.literal.type.params.list {
		if field.default_value != nil && names_in_caller_expression(field.default_value, parameter.name) {
			return nil, field.default_value.pos.offset, fmt.aprintf("'#caller_expression' names '%s'", parameter.name)
		}
	}
	return statements[:], problem, ""
}

@(private = "file")
collect_poly_names :: proc(type: ^ast.Expr, offsets: ^[dynamic]int) {
	visitor := ast.Visitor {
		data = offsets,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if poly, is_poly := node.derived.(^ast.Poly_Type); is_poly && poly.type != nil {
				append((^[dynamic]int)(visitor.data), poly.type.pos.offset)
			}
			return visitor
		},
	}
	ast.walk(&visitor, type)
}

@(private = "file")
exposed_use :: proc(session: ^sema.Session, file: ^syntax.File, procedure: Procedure, declared: int) -> (offset: int, ok: bool) {
	names, is_known := sema.names_of_declaration(session, file, procedure.declaration)
	if !is_known {
		return procedure.name.pos.offset, true
	}
	for name in names {
		if name.is_exposed && name.variable != nil && name.variable.ident != nil && name.variable.ident.pos.offset == declared {
			return name.name.pos.offset, true
		}
	}
	return
}

@(private = "file")
names_in_caller_expression :: proc(value: ^ast.Expr, name: string) -> bool {
	call, is_call := value.derived.(^ast.Call_Expr)
	if !is_call || len(call.args) == 0 {
		return false
	}
	directive, is_directive := call.expr.derived.(^ast.Basic_Directive)
	ident := identifier_of(call.args[0])
	return is_directive && directive.name == "caller_expression" && ident != nil && ident.name == name
}

@(private = "file")
is_passed_to_itself :: proc(found: ^refactor.Scan, file: ^syntax.File, procedure: Procedure, at: int, path: []^ast.Node) -> bool {
	for i := len(path) - 1; i > 0; i -= 1 {
		call, is_call := path[i - 1].derived.(^ast.Call_Expr)
		if !is_call {
			if _, is_pair := path[i - 1].derived.(^ast.Field_Value); !is_pair {
				if _, is_paren := path[i - 1].derived.(^ast.Paren_Expr); !is_paren {
					continue
				}
			}
			continue
		}
		callee := identifier_of(call.expr)
		if callee == nil || callee.name != procedure.name.name || is_another_local(found, file, procedure, callee) {
			continue
		}
		for argument, index in call.args {
			if argument != path[i] {
				continue
			}
			value := argument
			is_deleted := index == at || procedure.parameters[at].is_variadic && index > at
			if pair, is_pair := argument.derived.(^ast.Field_Value); is_pair {
				field := identifier_of(pair.field)
				value = pair.value
				is_deleted = field != nil && field.name == procedure.parameters[at].name
			}
			return is_deleted && (is_unevaluated(found, path[:i - 1]) || !must_keep(found, value))
		}
	}
	return false
}

@(private = "file")
is_another_local :: proc(found: ^refactor.Scan, file: ^syntax.File, procedure: Procedure, callee: ^ast.Ident) -> bool {
	name := refactor.name_at(found, callee.pos.offset)
	if name == nil || !name.has_target || !name.is_local {
		return false
	}
	return name.target.path != file.path || name.target.offset != procedure.name.pos.offset
}

@(private = "file")
discard_of :: proc(path: []^ast.Node) -> (statement: ^ast.Node, ok: bool) {
	at := len(path) - 1
	for at > 0 {
		if _, is_paren := path[at - 1].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		at -= 1
	}
	if at < 2 {
		return
	}
	assignment := path[at - 1].derived.(^ast.Assign_Stmt) or_return
	if len(assignment.lhs) != 1 || len(assignment.rhs) != 1 || assignment.op.kind != .Eq {
		return
	}
	blank := assignment.lhs[0].derived.(^ast.Ident) or_return
	if blank.name != "_" || refactor.statements_of(path[at - 2]) == nil {
		return
	}
	return assignment, true
}

@(private)
plan_deletion :: proc(r: ^Refactoring, deletion: ^Deletion) {
	if !for_each_file(r, deletion, delete_in_file) {
		return
	}
	drop_unused_imports(r)
	watch_calls(r)
}

@(private = "file")
delete_in_file :: proc(r: ^Refactoring, work: ^File_Work, deletion: ^Deletion) {
	for declaration in work.declarations {
		delete_from_signature(r, work, declaration, deletion)
		if r.reason != "" {
			return
		}
	}
	removed := make([dynamic]Removed)
	cuts := make([dynamic]Span)
	scans := make(map[^ast.Node]^refactor.Scan)
	for call in work.calls {
		outer, is_copied, is_dropped := removed_around(removed[:], call.call)
		if is_dropped {
			continue
		}
		is_ours, is_read := read_call(r, work, call, is_copied)
		if !is_read {
			return
		}
		if !is_ours {
			continue
		}
		if is_copied && is_in_literal(call, outer) {
			refuse_declaration(r, work, call.call.pos.offset, "a removed argument that has to stay calls it inside a procedure literal")
			return
		}
		delete_from_call(r, work, call, deletion, &removed, &cuts, &scans)
		if r.reason != "" {
			return
		}
	}
	slice.sort_by(cuts[:], proc(a, b: Span) -> bool {
		return a[0] < b[0] || a[0] == b[0] && a[1] > b[1]
	})
	write_lines(r, work, removed[:], cuts[:])
	for cut in cuts {
		if !is_inside_removed(removed[:], cut) {
			refactor.replace(&r.plan, work.file, cut[0], cut[1], "")
		}
	}
}

@(private = "file")
removed_around :: proc(removed: []Removed, call: ^ast.Call_Expr) -> (first: int, is_copied, is_dropped: bool) {
	for item in removed {
		start, end := syntax.extent_of(item.value)
		if start <= call.pos.offset && call.end.offset <= end {
			first, is_copied = start, true
			is_dropped ||= !item.is_kept
		}
	}
	return
}

@(private = "file")
is_inside_removed :: proc(removed: []Removed, cut: Span) -> bool {
	for item in removed {
		if is_part_of(cut, item.value) {
			return true
		}
	}
	return false
}

@(private = "file")
is_part_of :: proc(cut: Span, value: ^ast.Expr) -> bool {
	start, end := syntax.extent_of(value)
	return start < cut[0] && cut[1] < end
}

@(private = "file")
is_in_literal :: proc(call: Found_Call, from: int) -> bool {
	for node in call.path[:call.at] {
		if _, is_literal := node.derived.(^ast.Proc_Lit); is_literal && node.pos.offset >= from {
			return true
		}
	}
	return false
}

@(private = "file")
is_unevaluated :: proc(found: ^refactor.Scan, ancestors: []^ast.Node) -> bool {
	for node in ancestors {
		outer := node.derived.(^ast.Call_Expr) or_continue
		callee := outer.expr.derived.(^ast.Ident) or_continue
		switch callee.name {
		case "align_of", "offset_of", "size_of", "type_info_of", "type_of", "typeid_of":
			if name := refactor.name_at(found, callee.pos.offset); name != nil && name.written != nil && name.written.kind == .Builtin {
				return true
			}
		}
	}
	return false
}

@(private = "file")
delete_from_signature :: proc(r: ^Refactoring, work: ^File_Work, declaration: Found_Declaration, deletion: ^Deletion) {
	procedure := declaration.procedure
	if problem, is_refused := declaration_problem(procedure, declaration.path).?; is_refused {
		refuse_declaration(r, work, procedure.name.pos.offset, problem)
		return
	}
	at := deletion.at
	if at >= len(procedure.parameters) || procedure.parameters[at].name != deletion.name {
		refuse_declaration(r, work, procedure.name.pos.offset, fmt.aprintf("another variant of '%s' has other parameters", procedure.name.name))
		return
	}
	discards, problem, reason := uses_of_parameter(work.session, work.file, procedure, at)
	if reason != "" {
		refuse_declaration(r, work, problem, reason)
		return
	}
	code := work.file.text
	parameter := procedure.parameters[at]
	list := signature_list(code, procedure.literal)
	index := parameter.field_at
	if len(parameter.field.names) > 1 {
		spans := make([]Span, len(parameter.field.names))
		for name, i in parameter.field.names {
			first, last := syntax.extent_of(name)
			spans[i] = {first, last}
		}
		list = {code, spans[0][0] - 1, parameter.field.type.pos.offset, spans}
		index = parameter.name_at
	}
	start, end := removal_of(list, index, index)
	refactor.replace(&r.plan, work.file, start, end, "")
	for statement in discards {
		first, last := syntax.extent_of(statement)
		from, to := removal_of({code, 0, len(code), {{first, last}}}, 0, 0)
		if rest := strings.trim_left(code[to:], " \t"); strings.has_prefix(rest, ";") {
			to = len(code) - len(strings.trim_left(rest[1:], " \t"))
		}
		refactor.replace(&r.plan, work.file, from, to, "")
	}
}

@(private = "file")
scan_of :: proc(work: ^File_Work, call: Found_Call, scans: ^map[^ast.Node]^refactor.Scan) -> ^refactor.Scan {
	declaration := call.path[0]
	if found, is_known := scans[declaration]; is_known {
		return found
	}
	found, _ := refactor.scan(work.session, work.file, call.call.pos.offset)
	scans[declaration] = found
	return found
}

@(private = "file")
delete_from_call :: proc(r: ^Refactoring, work: ^File_Work, call: Found_Call, deletion: ^Deletion, removed: ^[dynamic]Removed, cuts: ^[dynamic]Span, scans: ^map[^ast.Node]^refactor.Scan) {
	arguments := read_arguments(work.session, work.file, call.call)
	parameters := r.signature
	first, last := -1, -1
	for argument, i in arguments {
		is_deleted := parameter_of(parameters, argument) == deletion.at
		if argument.name == "" && argument.count > 1 {
			covers := deletion.at < argument.slot + argument.count && (argument.slot <= deletion.at || parameters[deletion.at].is_variadic)
			if covers {
				value := syntax.source_of(work.file, argument.value)
				refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("one of the values of '%s' is the argument of '%s'", value, deletion.name))
				return
			}
			continue
		}
		if !is_deleted {
			continue
		}
		first = i if first < 0 else first
		last = i
	}
	if first < 0 || is_received_as_text(r, work, call) {
		return
	}
	for argument in arguments[first:last + 1] {
		found := scan_of(work, call, scans)
		if found == nil {
			refuse_declaration(r, work, call.call.pos.offset, "the code around a call could not be read")
			return
		}
		is_kept := !is_unevaluated(found, call.path[:call.at]) && must_keep(found, argument.value)
		if is_kept {
			if reason := keeping_problem(found, call, argument.value); reason != "" {
				value := syntax.source_of(work.file, argument.value)
				refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("'%s' has effects and %s", value, reason))
				return
			}
		}
		append(removed, Removed{argument.value, call, found, is_kept})
	}
	start, end := removal_of(call_list(work.file.text, call.call, arguments), first, last)
	append(cuts, Span{start, end})
}

@(private = "file")
must_keep :: proc(found: ^refactor.Scan, value: ^ast.Expr) -> bool {
	Walk :: struct {
		found: ^refactor.Scan,
		kept:  bool,
	}
	walk := Walk{found = found}
	visitor := ast.Visitor {
		data = &walk,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			walk := (^Walk)(visitor.data)
			found := walk.found
			#partial switch value in node.derived {
			case ^ast.Proc_Lit:
				return nil
			case ^ast.Call_Expr:
				walk.kept ||= !refactor.is_pure_call(found, value)
			case ^ast.Selector_Call_Expr, ^ast.Or_Return_Expr, ^ast.Or_Branch_Expr, ^ast.Slice_Expr, ^ast.Type_Assertion:
				walk.kept = true
			case ^ast.Index_Expr:
				type := sema.base_type(refactor.type_of_node(found, value.expr))
				if type == nil {
					walk.kept = true
					break
				}
				#partial switch _ in type.variant {
				case sema.Map:
				case:
					walk.kept ||= !refactor.is_constant(found, value.index)
				}
			case ^ast.Binary_Expr:
				#partial switch value.op.kind {
				case .Quo, .Mod, .Mod_Mod:
					walk.kept ||= !refactor.is_constant(found, value.right)
				}
			}
			return visitor
		},
	}
	ast.walk(&visitor, value)
	return walk.kept
}

@(private = "file")
keeping_problem :: proc(found: ^refactor.Scan, call: Found_Call, value: ^ast.Expr) -> string {
	#partial switch node in ast.unparen_expr(value).derived {
	case ^ast.Comp_Lit:
		if node.type == nil {
			return "has no type on its own"
		}
	case ^ast.Implicit_Selector_Expr, ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr, ^ast.Auto_Cast:
		return "has no type on its own"
	}
	if refactor.effects_of(found, value).runs_later != "" {
		return "runs something at the end of the block around it"
	}
	anchor, reason := refactor.anchor_of(call.path, call.at)
	if reason != "" {
		return reason
	}
	if anchor.is_file_level {
		return "is outside of a procedure"
	}
	evaluation := refactor.evaluation_of(call.path, anchor, call.at)
	switch {
	case evaluation.is_repeated:
		return "is evaluated again every time around the loop"
	case evaluation.is_conditional:
		return "is only evaluated sometimes"
	case evaluation.needs_constant:
		return "is in a constant"
	}
	if is_loud_before(found, anchor.statement, value.pos.offset) {
		return "code before it in the statement would then run after it"
	}
	return ""
}

@(private = "file")
is_loud_before :: proc(found: ^refactor.Scan, statement: ^ast.Node, limit: int) -> bool {
	Walk :: struct {
		found: ^refactor.Scan,
		limit: int,
		loud:  bool,
		skips: []^ast.Expr,
	}
	walk := Walk{found = found, limit = limit}
	if assignment, is_assignment := statement.derived.(^ast.Assign_Stmt); is_assignment {
		walk.skips = assignment.lhs
	}
	visitor := ast.Visitor {
		data = &walk,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			walk := (^Walk)(visitor.data)
			if node.pos.offset >= walk.limit {
				return nil
			}
			if !refactor.is_expression(node) || node.end.offset > walk.limit {
				return visitor
			}
			if _, is_name := node.derived.(^ast.Ident); is_name && slice.contains(walk.skips, cast(^ast.Expr)node) {
				return nil
			}
			effects := refactor.effects_of(walk.found, node)
			walk.loud ||= refactor.has_effects(effects) || effects.can_panic || effects.reads_memory || effects.reads_anything
			for read in effects.reads {
				walk.loud ||= walk.found.escaped[read.target.offset]
			}
			return nil
		},
	}
	ast.walk(&visitor, statement)
	return walk.loud
}

@(private = "file")
write_lines :: proc(r: ^Refactoring, work: ^File_Work, removed: []Removed, cuts: []Span) {
	lines := make([dynamic]Statement_Line)
	for item in removed {
		if item.is_kept {
			line := line_for(&lines, item)
			append(&line.kept, item.value)
		}
	}
	noted := make(map[sema.Target]bool)
	for item in removed {
		if item.is_kept {
			continue
		}
		first, last := syntax.extent_of(item.value)
		for &name in refactor.names_within(item.found, first, last) {
			if !name.has_target || !name.is_local || name.target in noted || refactor.is_member(&name) || name.written == nil || name.written.kind != .Variable {
				continue
			}
			is_declared_within := name.target.path == work.file.path && first <= name.target.offset && name.target.offset < last
			if is_declared_within || is_still_used(item.found, name.target, removed) {
				continue
			}
			noted[name.target] = true
			anchor, reason := refactor.anchor_of(item.call.path, item.call.at)
			text := work.file.text[name.start:name.end]
			start, _ := syntax.extent_of(anchor.statement)
			if reason != "" || anchor.is_file_level || name.target.offset >= start {
				refuse_declaration(r, work, name.start, fmt.aprintf("'%s' would be declared but not used", text))
				return
			}
			line := line_for(&lines, item)
			append(&line.named, text)
		}
	}
	for &statement in lines {
		anchor, _ := refactor.anchor_of(statement.call.path, statement.call.at)
		line, reason := refactor.open_line(&r.plan, work.file, anchor)
		if reason != "" {
			refuse_declaration(r, work, statement.call.call.pos.offset, reason)
			return
		}
		count := 0
		for name in statement.named {
			write_statement(&line, &count)
			refactor.write(&line.text, name)
		}
		slice.sort_by(statement.kept[:], proc(a, b: ^ast.Expr) -> bool {
			return a.end.offset < b.end.offset
		})
		for value in statement.kept {
			write_statement(&line, &count)
			copy_without(&line.text, work.file, value, cuts)
		}
		refactor.close_line(&line)
	}
}

@(private = "file")
copy_without :: proc(text: ^refactor.Text, file: ^syntax.File, value: ^ast.Expr, cuts: []Span) {
	cursor, last := syntax.extent_of(value)
	for cut in cuts {
		if cut[0] >= cursor && is_part_of(cut, value) {
			refactor.copy_code(text, file, cursor, cut[0])
			cursor = cut[1]
		}
	}
	refactor.copy_code(text, file, cursor, last)
}

@(private = "file")
write_statement :: proc(line: ^refactor.Line, count: ^int) {
	if count^ > 0 {
		refactor.write(&line.text, line.newline, line.indent)
	}
	count^ += 1
	refactor.write(&line.text, "_ = ")
}

@(private = "file")
line_for :: proc(lines: ^[dynamic]Statement_Line, item: Removed) -> ^Statement_Line {
	anchor, _ := refactor.anchor_of(item.call.path, item.call.at)
	for &line in lines {
		other, _ := refactor.anchor_of(line.call.path, line.call.at)
		if other.statement == anchor.statement {
			return &line
		}
	}
	append(lines, Statement_Line{item.call, item.found, make([dynamic]^ast.Expr), make([dynamic]string)})
	return &lines[len(lines) - 1]
}

@(private = "file")
is_still_used :: proc(found: ^refactor.Scan, target: sema.Target, removed: []Removed) -> bool {
	next: for &name in found.names {
		if !name.has_target || name.target != target || name.start == target.offset {
			continue
		}
		for item in removed {
			first, last := syntax.extent_of(item.value)
			if !item.is_kept && item.found == found && first <= name.start && name.start < last {
				continue next
			}
		}
		return true
	}
	return false
}
