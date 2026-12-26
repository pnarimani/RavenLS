package parameters

import "../../callers"
import "../../index"
import "../../refactor"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../usages"
import "../../workspace"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Variant :: enum u8 {
	One,
	All,
	Default,
}

@(private = "file")
Addition :: struct {
	name:    string,
	index:   int,
	value:   string,
	start:   int,
	uses:    []Parameter_Use,
	reads:   bool,
	variant: Variant,
}

@(private)
occurrences_of :: proc(x: ^Extraction) -> [][]^ast.Node {
	matches := refactor.equal_values(x.found, x.value)
	inside := make([dynamic][]^ast.Node)
	for path in matches {
		if len(path) <= x.body_at || path[x.body_at] != x.path[x.body_at] {
			continue
		}
		if can_be_replaced(x, path) {
			append(&inside, path)
		}
	}
	return inside[:]
}

@(private = "file")
can_be_replaced :: proc(x: ^Extraction, path: []^ast.Node) -> bool {
	for node in path[x.body_at:len(path) - 1] {
		if _, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
			return false
		}
	}
	return place_problem(x, path) == nil && refactor.use_of_value(x.found, path) == nil && refactor.changes_before_use(x.found, x.effects, x.body.pos.offset, path) == ""
}

@(private = "file")
new_name_of :: proc(r: ^Refactoring, x: ^Extraction) -> string {
	scopes := make([dynamic]refactor.Scope)
	append(&scopes, refactor.Scope{x.found, x.value.pos.offset})
	for site in r.variants {
		file := usages.file_at(r.search, site.path)
		if file == nil || site.path == x.file.path && site.offset == x.procedure.name.pos.offset {
			continue
		}
		if found, is_scanned := refactor.scan(usages.session_for(r.search, file), file, site.offset); is_scanned {
			append(&scopes, refactor.Scope{found, site.offset})
		}
	}
	return refactor.free_name_in(r.search.ctx, scopes[:], refactor.suggest_name(x.found, x.value))
}

@(private)
position_of_parameter :: proc(procedure: callers.Procedure, has_omissions: bool) -> int {
	for parameter, i in procedure.parameters {
		if parameter.is_variadic || has_omissions && parameter.field.default_value != nil {
			return i - parameter.name_at
		}
	}
	return len(procedure.parameters)
}

@(private)
write_declaration :: proc(plan: ^refactor.Plan, x: ^Extraction, file: ^syntax.File, procedure: callers.Procedure, name: string, index: int) -> (declared: refactor.Declared) {
	code := file.text
	list := signature_list(code, procedure.literal)
	field_at := len(list.items) if index >= len(procedure.parameters) else procedure.parameters[index].field_at
	insertion := insertion_of(list, field_at, "\r\n" if strings.contains(code, "\r\n") else "\n")
	written := refactor.begin_text(plan, file, insertion.at, insertion.at)
	refactor.write(&written, insertion.before)
	declared = refactor.declare(&written, name)
	refactor.write(&written, ": ")
	if x.type == nil && x.type_name != "" {
		refactor.write(&written, x.type_name)
	} else {
		at := procedure.declaration.pos.offset
		if problem, failed := refactor.write_type(&written, x.session, file, x.type, at).?; failed {
			refactor.refuse(plan, problem)
			return
		}
	}
	refactor.write(&written, insertion.after)
	refactor.finish_text(&written)
	return
}

@(private)
replace_values :: proc(plan: ^refactor.Plan, x: ^Extraction, places: [][]^ast.Node, name: string, declared: refactor.Declared) {
	for path in places {
		start, end := syntax.extent_of(path[len(path) - 1])
		written := refactor.begin_text(plan, x.file, start, end)
		refactor.use(&written, name, declared)
		refactor.finish_text(&written)
	}
}

@(private)
write_default :: proc(plan: ^refactor.Plan, x: ^Extraction, file: ^syntax.File, procedure: callers.Procedure, name: string) -> (declared: refactor.Declared) {
	code := file.text
	list := signature_list(code, procedure.literal)
	insertion := insertion_of(list, len(list.items), "\r\n" if strings.contains(code, "\r\n") else "\n")
	written := refactor.begin_text(plan, file, insertion.at, insertion.at)
	refactor.write(&written, insertion.before)
	declared = refactor.declare(&written, name)
	refactor.write(&written, ": ")
	if x.type == nil && x.type_name != "" {
		refactor.write(&written, x.type_name)
	} else {
		at := procedure.declaration.pos.offset
		if problem, failed := refactor.write_type(&written, x.session, file, x.type, at).?; failed {
			refactor.refuse(plan, problem)
			return
		}
	}
	refactor.write(&written, " = ")
	source := usages.session_for(plan.search, x.file)
	if failure, failed := refactor.copy_qualified(&written, source, x.file, x.value.pos.offset, x.value.end.offset, file, procedure.declaration.pos.offset).?; failed {
		refactor.refuse(plan, failure)
		return
	}
	refactor.write(&written, insertion.after)
	refactor.finish_text(&written)
	return
}

@(private = "file")
is_everywhere :: proc(r: ^Refactoring, target: sema.Target) -> bool {
	file := usages.file_at(r.search, target.path)
	if file == nil {
		return false
	}
	for name in ([]string{"windows_amd64", "linux_amd64", "darwin_arm64"}) {
		system := workspace.parse_target(name) or_return
		if !index.is_active(file, system) {
			return false
		}
	}
	for declaration in syntax.tree(file).decls {
		if _, is_conditional := declaration.derived.(^ast.When_Stmt); is_conditional {
			start, end := syntax.extent_of(declaration)
			if start <= target.offset && target.offset < end {
				return false
			}
		}
	}
	return true
}

@(private)
plan_extraction :: proc(r: ^Refactoring, start, end: int, variant: Variant) -> (is_planned: bool) {
	ctx := r.search.ctx
	first, reason, is_offered := analyze(r.search, ctx.file, start, end)
	if !is_offered || reason != nil {
		refactor.refuse(r, reason.? or_else "there is no expression to extract")
		return true
	}
	procedure := first.procedure
	subject, is_known := usages.subject_at(r.search, ctx.file, procedure.name.pos.offset)
	if !is_known {
		refactor.refusef(r, "the usages of '%s' cannot be found", procedure.name.name)
		return true
	}
	r.subject = subject
	if r.only == nil && subject.reach != .File && !request.take_turn(ctx) {
		return false
	}
	r.signature = slice.clone(procedure.parameters)
	for &parameter in r.signature {
		parameter.name = strings.clone(parameter.name)
	}
	if !callers.gather(r) {
		return !request.is_cancelled(ctx)
	}
	x, again, _ := analyze(r.search, ctx.file, start, end)
	if again != nil {
		refactor.refuse(r, again.?)
		return true
	}
	addition := Addition {
		variant = variant,
		value   = ctx.file.text[x.value.pos.offset:x.value.end.offset],
		start   = x.value.pos.offset,
		uses    = x.uses,
		reads   = x.effects.reads_memory || x.effects.reads_anything || x.effects.can_panic,
	}
	addition.name = new_name_of(r, &x)
	if addition.name == "" {
		refactor.refuse(r, "no free name was found")
		return true
	}
	addition.index = position_of_parameter(x.procedure, r.has_omissions)
	places := [][]^ast.Node{x.path}
	r.renamed_at = x.start
	if variant == .All {
		places = occurrences_of(&x)
		if len(places) < 2 {
			refactor.refuse(r, "the occurrences changed")
			return true
		}
	}
	write_variants(r, &x, addition, places)
	if r.reason != "" {
		return true
	}
	append(&r.watched, addition.name)
	if !callers.for_each_file(r, &addition, extract_in_file) {
		return !request.is_cancelled(ctx)
	}
	if !r.has_skipped {
		drop_unused_imports(r)
	}
	if r.only != nil {
		return !request.is_cancelled(ctx)
	}
	callers.watch_calls(r)
	if r.reason == "" && !request.is_cancelled(ctx) {
		refactor.check(&r.plan)
	}
	return !request.is_cancelled(ctx)
}

@(private = "file")
write_variants :: proc(r: ^Refactoring, x: ^Extraction, addition: Addition, places: [][]^ast.Node) {
	if len(r.variants) > 1 {
		for global in x.globals {
			if !is_everywhere(r, global) {
				refactor.refuse(r, "the expression uses a name that only some targets have, and the procedure has several variants")
				return
			}
		}
	}
	x.session = usages.session_for(r.search, x.file)
	for site in r.variants {
		file := usages.file_at(r.search, site.path)
		if file == nil {
			refactor.refusef(r, "%s cannot be read", site.path)
			return
		}
		work, is_found := callers.find_in_file(r, file)
		if !is_found {
			refactor.refusef(r, "a declaration in %s could not be read", site.path)
			return
		}
		declaration: callers.Found_Declaration
		for found in work.declarations {
			if found.procedure.name.pos.offset == site.offset {
				declaration = found
			}
		}
		procedure := declaration.procedure
		if problem, is_refused := callers.declaration_problem(procedure, declaration.path).?; is_refused {
			callers.refuse_declaration(r, &work, site.offset, problem)
			return
		}
		if !has_same_parameters(x.procedure, procedure) {
			callers.refuse_declaration(r, &work, site.offset, fmt.aprintf("another variant of '%s' has other parameters", procedure.name.name))
			return
		}
		if name, differs := parameter_of_another_type(x, file, procedure); differs {
			callers.refuse_declaration(r, &work, site.offset, fmt.aprintf("another variant of '%s' has another type for '%s'", procedure.name.name, name))
			return
		}
		declared: refactor.Declared
		if addition.variant == .Default {
			declared = write_default(&r.plan, x, file, procedure, addition.name)
		} else {
			declared = write_declaration(&r.plan, x, file, procedure, addition.name, addition.index)
		}
		if site.path == x.file.path && procedure.name.pos.offset == x.procedure.name.pos.offset {
			replace_values(&r.plan, x, places, addition.name, declared)
		}
		if r.reason != "" {
			return
		}
	}
}

@(private = "file")
has_same_parameters :: proc(first, second: callers.Procedure) -> bool {
	if len(first.parameters) != len(second.parameters) {
		return false
	}
	for parameter, i in first.parameters {
		other := second.parameters[i]
		if parameter.name != other.name || parameter.is_variadic != other.is_variadic {
			return false
		}
		if (parameter.field.default_value == nil) != (other.field.default_value == nil) {
			return false
		}
	}
	return true
}

@(private = "file")
parameter_of_another_type :: proc(x: ^Extraction, file: ^syntax.File, procedure: callers.Procedure) -> (name: string, is_found: bool) {
	for use in x.uses {
		own := x.procedure.parameters[use.index]
		if type_as_written(x.file, own.field) != type_as_written(file, procedure.parameters[use.index].field) {
			return own.name, true
		}
	}
	return
}

@(private = "file")
type_as_written :: proc(file: ^syntax.File, field: ^ast.Field) -> string {
	if field.type != nil {
		return syntax.source_of(file, field.type)
	}
	if literal, is_literal := field.default_value.derived.(^ast.Basic_Lit); is_literal {
		return fmt.aprint(literal.tok.kind)
	}
	return syntax.source_of(file, field.default_value)
}

@(private = "file")
extract_in_file :: proc(r: ^Refactoring, work: ^callers.File_Work, addition: ^Addition) {
	scans := make(map[^ast.Node]^refactor.Scan)
	calls := work.calls
	if r.only != nil && addition.variant != .Default {
		calls = with_calls_by_other_names(r, work, addition)
	}
	for call in calls {
		if r.only != nil && !can_move_the_column(r, call.call, addition) {
			r.has_skipped = true
			if call.call.pos.offset < addition.start && addition.variant != .Default {
				r.added_lines += lines_added_by(r, work, call, addition)
			}
			if r.reason != "" {
				return
			}
			continue
		}
		is_ours, is_read := callers.read_call(r, work, call)
		if !is_read {
			return
		}
		is_ours ||= call.is_known
		if is_ours && work.file.path == r.search.ctx.file.path && addition.start <= call.call.pos.offset && call.call.end.offset <= addition.start + len(addition.value) {
			callers.refuse_declaration(r, work, call.call.pos.offset, "the expression calls the procedure itself")
			return
		}
		if is_ours && addition.variant != .Default && !is_received_as_text(r, work, call) {
			pass_value(r, work, call, addition, &scans)
		}
		if r.reason != "" {
			return
		}
	}
}

@(private = "file")
MAX_ALIASES :: 16

@(private = "file")
with_calls_by_other_names :: proc(r: ^Refactoring, work: ^callers.File_Work, addition: ^Addition) -> []callers.Found_Call {
	calls := make([dynamic]callers.Found_Call)
	append(&calls, ..work.calls)
	copies_lines := strings.contains_rune(addition.value, '\n')
	for use in addition.uses {
		if value := r.signature[use.index].field.default_value; value != nil {
			copies_lines ||= strings.contains_rune(syntax.source_of(r.search.ctx.file, value), '\n')
		}
	}
	code := work.file.text
	next: for other in work.other_calls {
		call := other.call
		if call.pos.offset >= addition.start + len(addition.value) {
			continue
		}
		is_above := call.end.offset < addition.start && strings.contains_rune(code[call.end.offset:addition.start], '\n')
		if is_above && !copies_lines && !strings.contains_rune(code[call.pos.offset:call.end.offset], '\n') {
			continue
		}
		for known in work.calls {
			if known.call == call {
				continue next
			}
		}
		if calls_a_variant(r, work, call) {
			found := other
			found.is_known = true
			append(&calls, found)
		}
	}
	return calls[:]
}

@(private = "file")
calls_a_variant :: proc(r: ^Refactoring, work: ^callers.File_Work, call: ^ast.Call_Expr) -> bool {
	resolved := sema.call_at(work.session, work.file, call.open.offset + 1)
	if len(resolved.candidates) == 0 || resolved.group != nil && resolved.outcome != .Selected {
		return false
	}
	symbol := resolved.candidates[0].symbol
	for _ in 0 ..< MAX_ALIASES {
		if symbol == nil || symbol.alias == nil {
			break
		}
		symbol = symbol.alias
	}
	target := sema.target_of(work.session, symbol) or_return
	for variant in r.variants {
		if variant.path == target.path && variant.offset == target.offset {
			return true
		}
	}
	return false
}

@(private = "file")
can_move_the_column :: proc(r: ^Refactoring, call: ^ast.Call_Expr, addition: ^Addition) -> bool {
	if call.pos.offset >= addition.start + len(addition.value) {
		return false
	}
	return call.end.offset >= addition.start || !strings.contains_rune(r.only.text[call.end.offset:addition.start], '\n')
}

@(private = "file")
lines_added_by :: proc(r: ^Refactoring, work: ^callers.File_Work, call: callers.Found_Call, addition: ^Addition) -> int {
	if !call.is_known && len(r.carriers) > 0 {
		if is_ours, _ := callers.read_call(r, work, call); !is_ours {
			return 0
		}
	}
	arguments := callers.read_arguments(work.session, work.file, call.call)
	at, _, split := place_among(arguments, addition.index)
	if split != nil {
		return 0
	}
	insertion := insertion_of(call_list(work.file.text, call.call, arguments), at, "\n")
	lines := strings.count(insertion.before, "\n") + strings.count(insertion.after, "\n") + strings.count(addition.value, "\n")
	for use in addition.uses {
		file := work.file
		value, _ := argument_for(r.signature, arguments, use.index)
		if value == nil {
			file, value = r.search.ctx.file, r.signature[use.index].field.default_value
		}
		if value != nil {
			lines += strings.count(syntax.source_of(file, value), "\n")
		}
	}
	return lines
}

@(private = "file")
place_among :: proc(arguments: []callers.Argument, index: int) -> (at: int, is_named: bool, split: ^ast.Expr) {
	at = len(arguments)
	slots := 0
	for argument, i in arguments {
		if argument.name != "" {
			is_named = true
			continue
		}
		if argument.slot >= index {
			at = i
			break
		}
		if argument.slot + argument.count > index {
			return at, is_named, argument.value
		}
		slots += argument.count
	}
	is_named = at == len(arguments) && (is_named || slots < index)
	return
}

@(private = "file")
argument_for :: proc(parameters: []callers.Parameter, arguments: []callers.Argument, index: int) -> (value: ^ast.Expr, is_one_of_several: bool) {
	for argument in arguments {
		if argument.name == "" && argument.count > 1 && argument.slot <= index && index < argument.slot + argument.count {
			return nil, true
		}
		if callers.parameter_of(parameters, argument) == index {
			value = argument.value
		}
	}
	return
}

@(private = "file")
pass_value :: proc(r: ^Refactoring, work: ^callers.File_Work, call: callers.Found_Call, addition: ^Addition, scans: ^map[^ast.Node]^refactor.Scan) {
	arguments := callers.read_arguments(work.session, work.file, call.call)
	at, is_named, split := place_among(arguments, addition.index)
	if split != nil {
		value := syntax.source_of(work.file, split)
		callers.refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("the new argument would go between the values of '%s'", value))
		return
	}
	code := work.file.text
	insertion := insertion_of(call_list(code, call.call, arguments), at, "\r\n" if strings.contains(code, "\r\n") else "\n")
	found := callers.scan_of(work, call, scans)
	if found == nil {
		callers.refuse_declaration(r, work, call.call.pos.offset, "the code around a call could not be read")
		return
	}
	reads := addition.reads
	written := refactor.begin_text(&r.plan, work.file, insertion.at, insertion.at)
	refactor.write(&written, insertion.before)
	if is_named {
		refactor.write(&written, addition.name, " = ")
	}
	reads_argument, is_written := write_value(r, &written, work, call, arguments, addition, found)
	if !is_written {
		return
	}
	reads ||= reads_argument
	refactor.write(&written, insertion.after)
	refactor.finish_text(&written)
	if !reads {
		return
	}
	for argument in arguments[at:] {
		effects := refactor.effects_of(found, argument.value)
		if effects.calls != "" {
			callers.refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("'%s' would be called after the value of '%s' is read", effects.calls, addition.value))
			return
		}
	}
}

@(private = "file")
write_value :: proc(r: ^Refactoring, written: ^refactor.Text, work: ^callers.File_Work, call: callers.Found_Call, arguments: []callers.Argument, addition: ^Addition, found: ^refactor.Scan) -> (reads: bool, ok: bool) {
	declaring := r.search.ctx.file
	source := usages.session_for(r.search, declaring)
	resolved := sema.call_at(work.session, work.file, call.call.open.offset + 1)
	cursor := addition.start
	for use in addition.uses {
		ident := use.path[len(use.path) - 1]
		parameter := r.signature[use.index]
		replaced: ^ast.Node = ident
		from_file := work.file
		replacement, is_one_of_several := argument_for(r.signature, arguments, use.index)
		if is_one_of_several {
			callers.refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("the argument of '%s' is one of several values", parameter.name))
			return
		}
		is_default := replacement == nil
		if is_default {
			replacement = r.signature[use.index].field.default_value
			from_file = declaring
		}
		if replacement == nil {
			callers.refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("the argument of '%s' is unknown", parameter.name))
			return
		}
		reads_memory := false
		if is_default {
			if is_directive_value(replacement) {
				callers.refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("the default of '%s' means something else outside of the call", parameter.name))
				return
			}
			operand, is_known := sema.operand_between(source, declaring, replacement.pos.offset, replacement.end.offset)
			reads_memory = !is_known || operand.mode != .Constant
		} else {
			effects := refactor.effects_of(found, replacement)
			if effects.calls != "" || effects.leaves != "" || effects.creates {
				passed := syntax.source_of(work.file, replacement)
				callers.refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("'%s' would be evaluated twice", passed))
				return
			}
			reads_memory = refactor.may_be_changed(found, effects)
			reads ||= effects.can_panic
		}
		if reads_memory {
			reads = true
			for argument in arguments {
				if other := refactor.effects_of(found, argument.value); other.calls != "" {
					callers.refuse_declaration(r, work, call.call.pos.offset, fmt.aprintf("'%s' may change what '%s' reads", other.calls, syntax.source_of(from_file, replacement)))
					return
				}
			}
		}
		prefix, suffix, problem := conversion(r, work, call, resolved, use.index, replacement, from_file)
		if problem != "" {
			callers.refuse_declaration(r, work, call.call.pos.offset, problem)
			return
		}
		if reference, is_reference := replacement.derived.(^ast.Unary_Expr); is_reference && reference.op.kind == .And && len(use.path) > 1 {
			#partial switch parent in use.path[len(use.path) - 2].derived {
			case ^ast.Selector_Expr:
				replacement = reference.expr
			case ^ast.Deref_Expr:
				replaced, replacement = parent, reference.expr
			}
		}
		if from_file == work.file && holds_a_call(work, replacement) {
			callers.refuse_declaration(r, work, call.call.pos.offset, "an argument that would be written twice calls the procedure itself")
			return
		}
		from, to := syntax.extent_of(replaced)
		if failure, failed := refactor.copy_qualified(written, source, declaring, cursor, from, work.file, call.call.pos.offset).?; failed {
			callers.refuse_declaration(r, work, call.call.pos.offset, failure)
			return
		}
		start, end := syntax.extent_of(replacement)
		path := make([dynamic]^ast.Node, 0, len(use.path))
		append(&path, ..use.path)
		for path[len(path) - 1] != replaced {
			pop(&path)
		}
		is_wrapped := prefix == "" && suffix == "" && refactor.needs_parentheses(declaring.text, path[:], replacement)
		refactor.write(written, "(" if is_wrapped else prefix)
		if from_file == work.file {
			refactor.copy_code(written, work.file, start, end)
		} else if failure, failed := refactor.copy_qualified(written, source, declaring, start, end, work.file, call.call.pos.offset).?; failed {
			callers.refuse_declaration(r, work, call.call.pos.offset, failure)
			return
		}
		refactor.write(written, ")" if is_wrapped else suffix)
		cursor = to
	}
	if failure, failed := refactor.copy_qualified(written, source, declaring, cursor, addition.start + len(addition.value), work.file, call.call.pos.offset).?; failed {
		callers.refuse_declaration(r, work, call.call.pos.offset, failure)
		return
	}
	return reads, true
}

@(private = "file")
holds_a_call :: proc(work: ^callers.File_Work, value: ^ast.Expr) -> bool {
	first, last := syntax.extent_of(value)
	for call in work.calls {
		if first <= call.call.pos.offset && call.call.end.offset <= last {
			return true
		}
	}
	return false
}

@(private = "file")
is_directive_value :: proc(value: ^ast.Expr) -> bool {
	#partial switch node in value.derived {
	case ^ast.Basic_Directive:
		return true
	case ^ast.Call_Expr:
		_, is_directive := node.expr.derived.(^ast.Basic_Directive)
		return is_directive
	}
	return false
}

@(private = "file")
conversion :: proc(r: ^Refactoring, work: ^callers.File_Work, call: callers.Found_Call, resolved: sema.Call, index: int, argument: ^ast.Expr, file: ^syntax.File) -> (prefix, suffix, problem: string) {
	if len(resolved.candidates) == 0 {
		return "", "", "the parameters of a call are unknown"
	}
	type := sema.base_type(resolved.candidates[0].type)
	procedure, is_procedure := type.variant.(sema.Procedure)
	if !is_procedure || index >= len(procedure.parameters) {
		return "", "", "the parameters of a call are unknown"
	}
	wanted := sema.type_of(work.session, procedure.parameters[index])
	if wanted == nil {
		return "", "", "the type of an argument is unknown"
	}
	if ident, is_ident := argument.derived.(^ast.Ident); is_ident && ident.name == "nil" {
		type_text, failure := type_at_call(r, work, call, wanted)
		if failure != "" {
			return "", "", failure
		}
		is_wrapped := strings.has_prefix(type_text, "^") || strings.has_prefix(type_text, "[^]") || strings.has_prefix(type_text, "proc")
		return fmt.aprintf("(%s)(" if is_wrapped else "%s(", type_text), ")", ""
	}
	session := work.session if file == work.file else usages.session_for(r.search, file)
	found, is_scanned := refactor.scan(session, file, argument.pos.offset)
	default_name: string
	is_dependent: bool
	if is_scanned {
		default_name, is_dependent = refactor.context_dependence(found, argument)
	} else if literal, is_literal := argument.derived.(^ast.Basic_Lit); is_literal {
		is_dependent = true
		#partial switch literal.tok.kind {
		case .Integer:
			default_name = "int"
		case .Float:
			default_name = "f64"
		case .String:
			default_name = "string"
		}
	}
	name := sema.text_of_type(work.session, wanted)
	if is_dependent {
		if default_name == name {
			return
		}
		type_text, failure := type_at_call(r, work, call, wanted)
		if failure != "" {
			return "", "", failure
		}
		#partial switch value in argument.derived {
		case ^ast.Implicit_Selector_Expr, ^ast.Comp_Lit:
			return type_text, "", ""
		}
		return fmt.aprintf("%s(", type_text), ")", ""
	}
	given := sema.type_between(session, file, argument.pos.offset, argument.end.offset)
	if given == nil || sema.text_of_type(session, given) != name {
		return "", "", fmt.aprintf("the argument '%s' is not of the type of its parameter", file.text[argument.pos.offset:argument.end.offset])
	}
	return
}

@(private = "file")
type_at_call :: proc(r: ^Refactoring, work: ^callers.File_Work, call: callers.Found_Call, type: ^sema.Type) -> (written: string, failure: string) {
	text := refactor.begin_text(&r.plan, work.file, call.call.pos.offset, call.call.pos.offset)
	if problem, failed := refactor.write_type(&text, work.session, work.file, type, call.call.pos.offset).?; failed {
		return "", problem
	}
	return strings.to_string(text.builder), ""
}
