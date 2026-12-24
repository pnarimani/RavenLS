package variables

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private)
Extraction :: struct {
	session:     ^sema.Session,
	found:       ^refactor.Scan,
	file:        ^syntax.File,
	path:        []^ast.Node,
	at:          int,
	value:       ^ast.Expr,
	anchor:      refactor.Anchor,
	is_constant: bool,
	type:        ^sema.Type,
	written_as:  string,
	effects:     refactor.Effects,
}

@(private)
Occurrence :: struct {
	start, end: int,
	path:       []^ast.Node,
}

@(private = "file")
Offer :: struct {
	plan:   refactor.Plan,
	action: lsp.Code_Action,
}

@(private)
offer_extract :: proc(ctx: ^request.Context, search: ^usages.Search, start, end: int, actions: ^[dynamic]lsp.Code_Action) {
	x, reason, is_offered := analyze(search, ctx.file, start, end)
	if !is_offered {
		return
	}
	title := "Extract constant" if x.is_constant else "Extract variable"
	if reason != nil {
		refactor.append_disabled(ctx, actions, title, lsp.REFACTOR_EXTRACT, reason.?)
		return
	}
	single := prepare_offer(search, &x, nil, {}, title)
	occurrences, anchor, all_reason := occurrences_of(&x)
	every: ^Offer
	if len(occurrences) > 1 {
		every = prepare_offer(search, &x, occurrences, anchor, fmt.aprintf("%s, replace %d occurrences", title, len(occurrences)))
	}
	finish_offer(single, EXTRACT, start, end, actions)
	switch {
	case every != nil:
		finish_offer(every, EXTRACT_ALL, start, end, actions)
	case all_reason != nil:
		refactor.append_disabled(ctx, actions, fmt.aprintf("%s, replace all occurrences", title), lsp.REFACTOR_EXTRACT, all_reason.?)
	}
}

@(private = "file")
prepare_offer :: proc(search: ^usages.Search, x: ^Extraction, occurrences: []Occurrence, shared: refactor.Anchor, title: string) -> ^Offer {
	offer := new(Offer)
	refactor.begin(&offer.plan, search)
	declared := write_extraction(&offer.plan, x, occurrences, shared)
	offer.action = {title = title, kind = lsp.REFACTOR_EXTRACT}
	if offer.plan.reason != "" {
		offer.action.disabled = lsp.Disabled_Reason{offer.plan.reason}
	} else if position, is_placed := refactor.position_of_declared(&offer.plan, x.file, declared); is_placed {
		offer.action.command = refactor.rename_command(x.file.uri, position)
	}
	return offer
}

@(private = "file")
finish_offer :: proc(offer: ^Offer, data: string, start, end: int, actions: ^[dynamic]lsp.Code_Action) {
	if offer.plan.reason == "" {
		finish_action(&offer.plan, &offer.action, data, start, end)
	}
	append_action(&offer.plan, actions, offer.action)
}

@(private)
plan_extraction :: proc(plan: ^refactor.Plan, start, end: int, is_all: bool) {
	x, reason, is_offered := analyze(plan.search, plan.search.ctx.file, start, end)
	if !is_offered || reason != nil {
		refactor.refuse(plan, reason.? or_else "there is no expression to extract")
		return
	}
	occurrences: []Occurrence
	anchor: refactor.Anchor
	if is_all {
		occurrences, anchor, _ = occurrences_of(&x)
		if len(occurrences) < 2 {
			refactor.refuse(plan, "the occurrences changed")
			return
		}
	}
	write_extraction(plan, &x, occurrences, anchor)
}

@(private = "file")
analyze :: proc(search: ^usages.Search, file: ^syntax.File, start, end: int) -> (x: Extraction, reason: refactor.Reason, is_offered: bool) {
	selection := refactor.select(file, start, end)
	if len(selection.path) == 0 {
		return
	}
	at := selection.expression
	if selection.is_cursor {
		at = expression_at_cursor(selection.path) or_return
	}
	if at < 0 {
		if selection.reason != "" && is_inside_expression(selection.path) {
			return x, selection.reason, true
		}
		return
	}
	x.file, x.path, x.at = file, selection.path[:at + 1], at
	expression := cast(^ast.Expr)x.path[at]
	if !refactor.is_value_place(x.path) {
		return
	}
	x.value = ast.unparen_expr(expression)
	x.session = usages.session_for(search, file)
	x.found = refactor.scan(x.session, file, expression.pos.offset) or_return
	operand := sema.operand_between(x.session, file, x.value.pos.offset, x.value.end.offset) or_return
	#partial switch operand.mode {
	case .Invalid, .Type, .Builtin, .Group, .Import, .Label, .No_Value:
		return
	}
	if operand.symbol != nil && is_name(x.value) {
		#partial switch operand.symbol.kind {
		case .Procedure, .Group:
			return
		}
	}
	count := sema.value_count_between(x.session, file, x.value.pos.offset, x.value.end.offset)
	if count == 0 {
		return
	}
	if count > 1 {
		return x, "the expression has several values", !selection.is_cursor
	}
	if reason = refactor.use_of_value(x.found, x.path); reason != nil {
		return x, reason, !selection.is_cursor
	}
	is_offered = true
	anchor, anchor_reason := refactor.anchor_of(x.path, at)
	x.anchor = anchor
	if anchor_reason != "" {
		return x, anchor_reason, true
	}
	evaluation := refactor.evaluation_of(x.path, anchor, at)
	constant := refactor.is_constant(x.found, x.value)
	x.is_constant = constant && (anchor.is_file_level || evaluation.needs_constant || evaluation.is_case_value || stays_constant(&x))
	if !x.is_constant && anchor.is_file_level {
		return x, "only a constant can be declared outside of a procedure", !selection.is_cursor
	}
	if !x.is_constant && evaluation.needs_constant {
		return x, "only a constant can be used here", true
	}
	x.effects = refactor.effects_of(x.found, x.value)
	if callee, is_received := refactor.receives_code(x.session, x.file, x.path); is_received {
		return x, fmt.aprintf("'%s' receives the code of its arguments as text", callee), true
	}
	if x.effects.placed != "" {
		return x, placed_reason(x.effects.placed), true
	}
	if unknown, is_unknown := unknown_name(x.found, x.value); is_unknown {
		return x, fmt.aprintf("'%s' is unknown here", unknown), true
	}
	if x.effects.runs_later != "" {
		return x, runs_later_reason(x.effects.runs_later), true
	}
	if reason = own_names_problem(&x); reason != nil {
		return
	}
	if !constant {
		if reason = evaluation_problem(&x, evaluation); reason != nil {
			return
		}
		if reason = order_problem(&x); reason != nil {
			return
		}
	}
	x.type, x.written_as, reason = refactor.written_type(x.found, x.path)
	if x.is_constant {
		if default_name, _ := refactor.context_dependence(x.found, x.value); default_name != "" {
			x.type, x.written_as, reason = nil, "", nil
		}
	}
	return
}

@(private = "file")
stays_constant :: proc(x: ^Extraction) -> bool {
	path := x.path[:x.at + 1]
	return refactor.folds_when_constant(x.session, x.file, path) || !refactor.fits_context(x.found, path) || is_given_to_compiler(x, path)
}

@(private = "file")
is_given_to_compiler :: proc(x: ^Extraction, path: []^ast.Node) -> bool {
	at := len(path) - 1
	for at > 0 {
		#partial switch parent in path[at - 1].derived {
		case ^ast.Paren_Expr, ^ast.Field_Value:
			at -= 1
			continue
		case ^ast.Call_Expr:
			return parent.expr != path[at] && takes_constant(x, parent, path[at])
		}
		break
	}
	return false
}

@(private = "file")
takes_constant :: proc(x: ^Extraction, call: ^ast.Call_Expr, argument: ^ast.Node) -> bool {
	callee := ast.unparen_expr(call.expr)
	operand, ok := sema.operand_of_expression(x.session, x.file, callee)
	if !ok || operand.mode == .Type {
		return false
	}
	position := 0
	for given, i in call.args {
		if cast(^ast.Node)given == argument {
			position = i
		}
	}
	if operand.symbol != nil {
		symbol := operand.symbol
		for symbol.alias != nil && symbol.alias != symbol {
			symbol = symbol.alias
		}
		if operand.mode == .Builtin || symbol.builtin == .Intrinsic {
			return is_constant_parameter(symbol.name, position)
		}
	}
	if operand.mode != .Group {
		return is_polymorphic_parameter(operand.type, argument, position)
	}
	if selector, is_selector := callee.derived.(^ast.Selector_Expr); is_selector {
		callee = selector.field
	}
	for meaning in sema.meanings_at(x.session, x.file, callee.pos.offset) {
		if is_polymorphic_parameter(sema.type_of(x.session, meaning), argument, position) {
			return true
		}
	}
	return false
}

@(private = "file")
is_constant_parameter :: proc(builtin: string, position: int) -> bool {
	switch {
	case builtin == "swizzle" || builtin == "simd_shuffle":
		return position > 0
	case builtin == "alloca" || strings.has_prefix(builtin, "prefetch_") || strings.has_prefix(builtin, "simd_lanes_"):
		return position == 1
	case strings.has_prefix(builtin, "fixed_point_"):
		return position == 2
	case builtin == "return_address" || builtin == "frame_address" || builtin == "has_target_feature":
		return true
	}
	return strings.has_prefix(builtin, "atomic_") || strings.has_prefix(builtin, "constant_") || strings.has_prefix(builtin, "type_") || strings.has_prefix(builtin, "objc_") || strings.has_suffix(builtin, "_explicit")
}

@(private = "file")
is_polymorphic_parameter :: proc(type: ^sema.Type, argument: ^ast.Node, position: int) -> bool {
	signature := sema.base_type(type)
	if signature == nil {
		return false
	}
	procedure := signature.variant.(sema.Procedure) or_return
	if procedure.node == nil || procedure.node.params == nil {
		return false
	}
	named := ""
	if pair, is_pair := argument.derived.(^ast.Field_Value); is_pair {
		if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
			named = ident.name
		}
	}
	index := 0
	for field in procedure.node.params.list {
		for name in field.names {
			poly, is_poly := name.derived.(^ast.Poly_Type)
			if named == "" && index == position {
				return is_poly
			}
			if is_poly && named != "" && poly.type != nil && poly.type.name == named {
				return true
			}
			index += 1
		}
	}
	return false
}

@(private = "file")
expression_at_cursor :: proc(path: []^ast.Node) -> (at: int, ok: bool) {
	at = len(path) - 1
	if !refactor.is_expression(path[at]) {
		return
	}
	climbing: for at > 0 && refactor.is_expression(path[at - 1]) {
		node := path[at]
		_, is_ident := node.derived.(^ast.Ident)
		#partial switch parent in path[at - 1].derived {
		case ^ast.Paren_Expr:
		case ^ast.Call_Expr:
			if !is_ident && parent.expr != node {
				break climbing
			}
			if !is_ident {
				if _, is_selector := node.derived.(^ast.Selector_Expr); !is_selector {
					break climbing
				}
			}
		case ^ast.Field_Value:
			if parent.field != node {
				break climbing
			}
		case:
			if !is_ident {
				break climbing
			}
		}
		at -= 1
	}
	_, is_bare := path[at].derived.(^ast.Ident)
	return at, !is_bare
}

@(private = "file")
is_inside_expression :: proc(path: []^ast.Node) -> bool {
	#reverse for node in path {
		if refactor.is_expression(node) {
			return true
		}
	}
	return false
}

@(private = "file")
is_name :: proc(node: ^ast.Expr) -> bool {
	#partial switch _ in node.derived {
	case ^ast.Ident, ^ast.Selector_Expr:
		return true
	}
	return false
}

@(private = "file")
evaluation_problem :: proc(x: ^Extraction, evaluation: refactor.Evaluation) -> refactor.Reason {
	if evaluation.repeated != nil {
		if reason := repeated_problem(x, evaluation); reason != nil {
			return reason
		}
	}
	if !evaluation.is_conditional {
		return nil
	}
	switch {
	case x.effects.calls != "":
		return fmt.aprintf("it is only evaluated sometimes, and '%s' would always be called", x.effects.calls)
	case x.effects.leaves != "":
		return fmt.aprintf("it is only evaluated sometimes, and '%s' would always be checked", x.effects.leaves)
	case x.effects.can_panic:
		return "it is only evaluated sometimes, and could fail when it is not needed"
	}
	return nil
}

@(private = "file")
repeated_problem :: proc(x: ^Extraction, evaluation: refactor.Evaluation) -> refactor.Reason {
	switch {
	case evaluation.is_post:
		return "a loop evaluates it again every time"
	case x.effects.calls != "":
		return fmt.aprintf("a loop evaluates it again every time, and '%s' would be called only once", x.effects.calls)
	case x.effects.leaves != "":
		return fmt.aprintf("a loop evaluates it again every time, and '%s' would be checked only once", x.effects.leaves)
	case x.effects.creates:
		return "a loop creates it again every time"
	}
	start, end := syntax.extent_of(evaluation.repeated)
	if reason := refactor.changes_between(x.found, x.effects, start, end); reason != "" {
		return fmt.aprintf("a loop evaluates it again every time, and %s", reason)
	}
	return nil
}

@(private = "file")
order_problem :: proc(x: ^Extraction) -> refactor.Reason {
	anchor_start, _ := syntax.extent_of(x.anchor.statement)
	start := x.value.pos.offset
	if reason := refactor.order_changes(x.found, x.effects, x.path, x.anchor.at); reason != nil {
		return reason
	}
	if reason := refactor.changes_between(x.found, x.effects, anchor_start - 1, start); reason != "" {
		return reason
	}
	return nil
}

@(private = "file")
own_names_problem :: proc(x: ^Extraction) -> refactor.Reason {
	anchor_start, _ := syntax.extent_of(x.anchor.statement)
	start := x.value.pos.offset
	for &name in refactor.names_within(x.found, start, x.value.end.offset) {
		if name.is_local && !refactor.is_member(&name) && name.target.offset >= anchor_start && name.target.offset < start {
			return fmt.aprintf("'%s' is declared by the statement itself", x.file.text[name.start:name.end])
		}
	}
	return nil
}

@(private = "file")
write_extraction :: proc(plan: ^refactor.Plan, x: ^Extraction, occurrences: []Occurrence, shared: refactor.Anchor) -> (declared: refactor.Declared) {
	anchor := shared if len(occurrences) > 0 else x.anchor
	line, reason := refactor.open_line(plan, x.file, anchor)
	if reason != "" {
		refactor.refuse(plan, reason)
		return
	}
	anchor_start, _ := syntax.extent_of(anchor.statement)
	base := refactor.suggest_name(x.found, x.value)
	if x.is_constant {
		base = strings.to_upper(base)
	}
	name := refactor.free_name(plan.search.ctx, x.found, anchor_start, base)
	if name != base && !x.is_constant {
		if other := type_name(x); other != "" && refactor.free_name(plan.search.ctx, x.found, anchor_start, other) == other {
			name = other
		}
	}
	if name == "" {
		refactor.refuse(plan, "no free name was found")
		return
	}
	declared = refactor.declare(&line.text, name)
	if x.type != nil || x.written_as != "" {
		refactor.write(&line.text, " : " if x.is_constant else ": ", x.written_as)
		if x.type != nil {
			if problem, failed := refactor.write_type(&line.text, x.session, x.file, x.type, anchor_start).?; failed {
				refactor.refuse(plan, problem)
				return
			}
		}
		refactor.write(&line.text, " : " if x.is_constant else " = ")
	} else {
		refactor.write(&line.text, " :: " if x.is_constant else " := ")
	}
	refactor.copy_code(&line.text, x.file, x.value.pos.offset, x.value.end.offset)
	refactor.close_line(&line)
	if len(occurrences) == 0 {
		start, end := syntax.extent_of(x.path[x.at])
		replace_with(plan, x.file, start, end, name, declared)
	}
	for occurrence in occurrences {
		replace_with(plan, x.file, occurrence.start, occurrence.end, name, declared)
	}
	append(&plan.watched, name)
	return
}

@(private = "file")
type_name :: proc(x: ^Extraction) -> string {
	type := sema.type_between(x.session, x.file, x.value.pos.offset, x.value.end.offset)
	for type != nil {
		#partial switch variant in type.variant {
		case sema.Pointer:
			type = variant.element
			continue
		case sema.Named:
			return refactor.snake_case(variant.symbol.name) if variant.symbol != nil else ""
		}
		break
	}
	return ""
}

@(private = "file")
replace_with :: proc(plan: ^refactor.Plan, file: ^syntax.File, start, end: int, name: string, declared: refactor.Declared) {
	text := refactor.begin_text(plan, file, start, end)
	refactor.use(&text, name, declared)
	refactor.finish_text(&text)
}
