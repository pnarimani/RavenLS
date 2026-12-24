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
	offer_one(search, &x, nil, {}, title, EXTRACT, start, end, actions)
	occurrences, anchor, all_reason := occurrences_of(&x)
	if len(occurrences) > 1 {
		offer_one(search, &x, occurrences, anchor, fmt.aprintf("%s, replace %d occurrences", title, len(occurrences)), EXTRACT_ALL, start, end, actions)
	} else if all_reason != nil {
		refactor.append_disabled(ctx, actions, fmt.aprintf("%s, replace all occurrences", title), lsp.REFACTOR_EXTRACT, all_reason.?)
	}
}

@(private = "file")
offer_one :: proc(search: ^usages.Search, x: ^Extraction, occurrences: []Occurrence, shared: refactor.Anchor, title, data: string, start, end: int, actions: ^[dynamic]lsp.Code_Action) {
	plan: refactor.Plan
	refactor.begin(&plan, search)
	declared := write_extraction(&plan, x, occurrences, shared)
	action := lsp.Code_Action{title = title, kind = lsp.REFACTOR_EXTRACT}
	if plan.reason != "" {
		action.disabled = lsp.Disabled_Reason{plan.reason}
		append_action(&plan, actions, action)
		return
	}
	if position, is_placed := refactor.position_of_declared(&plan, x.file, declared); is_placed {
		action.command = refactor.rename_command(x.file.uri, position)
	}
	finish_action(&plan, &action, data, start, end)
	append_action(&plan, actions, action)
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
	if !is_value_place(x.path) {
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
		return x, "the expression has several values", true
	}
	is_offered = true
	if reason = use_of_value(&x); reason != nil {
		return
	}
	anchor, anchor_reason := refactor.anchor_of(x.path, at)
	x.anchor = anchor
	if anchor_reason != "" {
		return x, anchor_reason, true
	}
	evaluation := refactor.evaluation_of(x.path, anchor, at)
	constant := refactor.is_constant(x.found, x.value)
	x.is_constant = constant && (anchor.is_file_level || evaluation.needs_constant || evaluation.is_case_value)
	if !x.is_constant && anchor.is_file_level {
		return x, "only a constant can be declared outside of a procedure", true
	}
	if !x.is_constant && evaluation.needs_constant {
		return x, "only a constant can be used here", true
	}
	x.effects = refactor.effects_of(x.found, x.value)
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
	x.type, reason = written_type(&x)
	return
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

@(private)
is_value_place :: proc(path: []^ast.Node) -> bool {
	node := path[len(path) - 1]
	#partial switch value in node.derived {
	case ^ast.Field_Value, ^ast.Ellipsis, ^ast.Undef, ^ast.Proc_Lit, ^ast.Proc_Group:
		return false
	case ^ast.Ident:
		if value.name == "nil" || value.name == "_" {
			return false
		}
	case ^ast.Binary_Expr:
		if refactor.is_range_operator(value.op.kind) {
			return false
		}
	case ^ast.Call_Expr:
		if value.inlining != .None {
			return false
		}
	}
	for ancestor in path[:len(path) - 1] {
		#partial switch holder in ancestor.derived {
		case ^ast.Attribute, ^ast.Import_Decl, ^ast.Foreign_Import_Decl:
			return false
		case ^ast.Call_Expr:
			if _, is_directive := ast.unparen_expr(holder.expr).derived.(^ast.Basic_Directive); is_directive {
				return false
			}
		}
	}
	at := len(path) - 1
	for at > 0 {
		if _, is_paren := path[at - 1].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		at -= 1
	}
	if at == 0 {
		return false
	}
	if _, is_statement := path[at - 1].derived.(^ast.Expr_Stmt); is_statement {
		return false
	}
	#partial switch parent in path[len(path) - 2].derived {
	case ^ast.Selector_Expr:
		return parent.field != node
	case ^ast.Implicit_Selector_Expr:
		return false
	case ^ast.Type_Assertion:
		return parent.type != node
	case ^ast.Type_Cast:
		return parent.type != node
	case ^ast.Field_Value:
		return parent.field != node
	case ^ast.Call_Expr:
		return parent.expr != node
	case ^ast.Value_Decl:
		for name in parent.names {
			if name == node {
				return false
			}
		}
		return parent.type != node
	case ^ast.Branch_Stmt:
		return false
	}
	return true
}

@(private)
use_of_value :: proc(x: ^Extraction) -> refactor.Reason {
	at := x.at
	for at > 0 {
		if _, is_paren := x.path[at - 1].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		at -= 1
	}
	node := x.path[at]
	if at == 0 {
		return nil
	}
	#partial switch parent in x.path[at - 1].derived {
	case ^ast.Or_Else_Expr:
		if parent.x == node {
			return "'or_else' needs the second value of the expression"
		}
	case ^ast.Or_Return_Expr:
		return "'or_return' needs the last value of the expression"
	case ^ast.Or_Branch_Expr:
		return "the expression after it needs its last value"
	case ^ast.Value_Decl:
		if len(parent.names) > 1 && len(parent.values) == 1 {
			return "the declaration takes several values of the expression"
		}
	case ^ast.Assign_Stmt:
		if len(parent.lhs) > 1 && len(parent.rhs) == 1 {
			return "the assignment takes several values of the expression"
		}
	}
	return place_use(x)
}

@(private = "file")
place_use :: proc(x: ^Extraction) -> refactor.Reason {
	at := x.at
	climbing: for at > 0 {
		node := x.path[at]
		#partial switch parent in x.path[at - 1].derived {
		case ^ast.Paren_Expr:
		case ^ast.Selector_Expr:
			if parent.expr != node || refactor.is_indirect(refactor.type_of_node(x.found, node)) {
				break climbing
			}
		case ^ast.Index_Expr:
			if parent.expr != node || !holds_parts(x, node) {
				break climbing
			}
		case ^ast.Matrix_Index_Expr:
			if parent.expr != node {
				break climbing
			}
		case:
			break climbing
		}
		at -= 1
	}
	if at == 0 {
		return nil
	}
	top := x.path[at]
	#partial switch parent in x.path[at - 1].derived {
	case ^ast.Assign_Stmt:
		for target in parent.lhs {
			if target == top {
				return "it is assigned to"
			}
		}
		if at > 1 {
			if _, is_switch := x.path[at - 2].derived.(^ast.Type_Switch_Stmt); is_switch && is_by_reference(parent.lhs) {
				return "the switch refers to it"
			}
		}
	case ^ast.Unary_Expr:
		if parent.op.kind == .And {
			return "its address is taken"
		}
	case ^ast.Slice_Expr:
		if parent.expr == top && holds_parts(x, top) {
			return "it is sliced, which needs the array itself"
		}
	case ^ast.Range_Stmt:
		if parent.expr == top && (is_by_reference(parent.vals) || holds_parts(x, top) && is_stored(x.value)) {
			return "the loop works on it in place"
		}
	case ^ast.Selector_Call_Expr:
		if parent.expr == top {
			return "the call may change it"
		}
	}
	return nil
}

@(private = "file")
holds_parts :: proc(x: ^Extraction, node: ^ast.Node) -> bool {
	type := refactor.type_of_node(x.found, node)
	return type != nil && sema.holds_its_parts(type)
}

@(private = "file")
is_stored :: proc(value: ^ast.Expr) -> bool {
	#partial switch _ in value.derived {
	case ^ast.Call_Expr, ^ast.Comp_Lit, ^ast.Basic_Lit, ^ast.Binary_Expr:
		return false
	}
	return true
}

@(private = "file")
is_by_reference :: proc(names: []^ast.Expr) -> bool {
	for name in names {
		if name == nil {
			continue
		}
		if reference, is_unary := name.derived.(^ast.Unary_Expr); is_unary && reference.op.kind == .And {
			return true
		}
	}
	return false
}

@(private = "file")
evaluation_problem :: proc(x: ^Extraction, evaluation: refactor.Evaluation) -> refactor.Reason {
	if evaluation.is_repeated {
		return "a loop evaluates it again every time"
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
order_problem :: proc(x: ^Extraction) -> refactor.Reason {
	anchor_start, _ := syntax.extent_of(x.anchor.statement)
	start := x.value.pos.offset
	if refactor.has_effects(x.effects) {
		for i in x.anchor.at ..< x.at {
			if reason := earlier_parts_problem(x.found, x.effects, x.path[i], x.path[i + 1]); reason != nil {
				return reason
			}
		}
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
