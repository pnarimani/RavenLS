package variables

import "../../refactor"
import "../../sema"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:strings"

@(private)
Value_Info :: struct {
	default_name: string,
	is_dependent: bool,
	declared:     string,
	type:         string,
	own_type:     string,
	kind:         ^sema.Type,
	constant:     sema.Value,
	needed:       []Needed,
	effects:      refactor.Effects,
	is_constant_compound: bool,
}

@(private = "file")
Needed :: struct {
	name:         string,
	target:       sema.Target,
	is_import:    bool,
	is_only_such: bool,
}

@(private)
value_info :: proc(found: ^Inlining) -> (info: Value_Info) {
	session, file := found.session, found.file
	value := ast.unparen_expr(found.value)
	found.value = value
	start, end := value.pos.offset, value.end.offset
	info.default_name, info.is_dependent = refactor.context_dependence(found.found, value)
	if ident, is_ident := value.derived.(^ast.Ident); is_ident && ident.name == "nil" {
		info.is_dependent = true
	}
	if type := found.declaration.type; type != nil {
		info.declared = file.text[type.pos.offset:type.end.offset]
	}
	if symbol := sema.find_target(session, found.target); symbol != nil {
		type := sema.type_of(session, symbol)
		info.type = sema.text_of_type(session, type)
		info.kind = type
		info.is_constant_compound = sema.value_between(session, file, start, end) != nil && sema.holds_its_parts(type)
	}
	info.own_type = sema.text_of_type(session, sema.default_type(sema.type_between(session, file, start, end)))
	info.constant = sema.value_between(session, file, start, end)
	info.effects = refactor.effects_of(found.found, value)
	info.is_constant_compound |= is_constant_compound(found.found, value)

	needed := make([dynamic]Needed)
	ranges := [][2]int{{start, end}, {}}
	if type := found.declaration.type; type != nil {
		ranges[1] = {type.pos.offset, type.end.offset}
	}
	for range in ranges {
		for &name in refactor.names_within(found.found, range[0], range[1]) {
			is_inside := name.target.path == file.path && name.target.offset >= range[0] && name.target.offset < range[1]
			if name.has_target && !refactor.is_member(&name) && !is_inside {
				is_import := name.written != nil && name.written.kind == .Import
				text := file.text[name.start:name.end]
				append(&needed, Needed{text, name.target, is_import, is_only_such(found, text, name.target)})
			}
		}
	}
	info.needed = needed[:]
	return
}

@(private = "file")
is_only_such :: proc(found: ^Inlining, text: string, target: sema.Target) -> bool {
	if !found.is_local || strings.contains(found.file.text[found.found.start:found.found.end], "using") {
		return false
	}
	for &name in found.found.names {
		if !refactor.is_member(&name) && found.file.text[name.start:name.end] == text && (!name.has_target || name.target != target) {
			return false
		}
	}
	return true
}

@(private)
local_problem :: proc(found: ^Inlining, value: ^Value_Info, uses: []usages.Usage) -> refactor.Reason {
	for &usage in uses {
		#partial switch usage.role {
		case .Write, .Read_Write:
			return "it is assigned again"
		case .Address, .Place:
			return "its address is taken"
		}
	}
	if !found.declaration.is_mutable {
		return nil
	}
	effects := value.effects
	if refactor.has_effects(effects) || effects.creates {
		what := effects.calls != "" ? effects.calls : effects.leaves
		switch {
		case len(uses) == 0 && refactor.has_effects(effects):
			return "its value has effects, and it is never used"
		case len(uses) == 0:
			return nil
		case len(uses) > 1 && what != "":
			return fmt.aprintf("'%s' would be called %d times", what, len(uses))
		case len(uses) > 1:
			return fmt.aprintf("its value would be created %d times", len(uses))
		}
		return moved_effects_problem(found, value, &uses[0])
	}
	if len(uses) == 0 {
		return "its value can fail, and it is never used" if effects.can_panic else nil
	}
	for &usage in uses {
		if reason := refactor.changes_before_use(found.found, effects, found.value.end.offset, usage.path); reason != "" {
			return reason
		}
	}
	return nil
}

@(private = "file")
moved_effects_problem :: proc(found: ^Inlining, value: ^Value_Info, usage: ^usages.Usage) -> refactor.Reason {
	at := len(found.path) - 1
	if at == 0 || len(usage.path) <= at || usage.path[at - 1] != found.path[at - 1] {
		return "its value has effects, which would happen at another time"
	}
	statement := usage.path[at]
	for node in usage.path[at:] {
		#partial switch _ in node.derived {
		case ^ast.Block_Stmt, ^ast.Case_Clause, ^ast.Proc_Lit, ^ast.Defer_Stmt:
			return "its value has effects, and it is used where it is evaluated only sometimes or more than once"
		}
	}
	evaluation := refactor.evaluation_of(usage.path, {kind = .Line, statement = statement, at = at}, len(usage.path) - 1)
	if evaluation.is_conditional || evaluation.is_repeated {
		return "its value has effects, and it is used where it is evaluated only sometimes or more than once"
	}
	list := refactor.statements_of(found.path[at - 1])
	is_between := false
	for between in list {
		if cast(^ast.Node)between == statement {
			break
		}
		if is_between {
			other := refactor.effects_of(found.found, between)
			_, is_declaration := between.derived.(^ast.Value_Decl)
			if !is_declaration || other.calls != "" || other.leaves != "" || refactor.may_be_changed(found.found, other) {
				return "its value has effects, and there is code in between that may depend on when they happen"
			}
		}
		is_between ||= cast(^ast.Node)between == found.path[at]
	}
	if reason := refactor.order_changes(found.found, value.effects, usage.path, at); reason != nil {
		return reason
	}
	if reason := refactor.changes_between(found.found, value.effects, found.value.end.offset, usage.start); reason != "" {
		return reason
	}
	return nil
}

@(private)
write_use :: proc(found: ^Inlining, value: ^Value_Info, usage: ^usages.Usage, others: []^ast.Node = nil) {
	plan := found.plan
	#partial switch usage.role {
	case .Write, .Read_Write:
		refactor.refuse(plan, "it is assigned again")
		return
	case .Address, .Place:
		refactor.refuse(plan, "its address is taken")
		return
	}
	path, start, end := usage.path, usage.start, usage.end
	if len(path) > 1 {
		if selector, is_selector := path[len(path) - 2].derived.(^ast.Selector_Expr); is_selector && selector.field == cast(^ast.Ident)path[len(path) - 1] {
			path = path[:len(path) - 1]
			start, end = syntax.extent_of(selector)
		}
	}
	file := usage.file
	if value.effects.of_folder != "" && os.dir(file.path) != os.dir(found.file.path) {
		refactor.refusef(plan, "'%s' reads relative to the folder it is written in, and it is used in another one", value.effects.of_folder)
		return
	}
	if callee, is_received := refactor.receives_code(usage.session, file, path); is_received {
		refactor.refusef(plan, "'%s' receives the code of its arguments as text", callee)
		return
	}
	if problem, failed := capture_problem(found, value, usage, start).?; failed {
		refactor.refuse(plan, problem)
		return
	}
	if problem, failed := constant_problem(found, value, usage.session, file, path, others).?; failed {
		refactor.refuse(plan, problem)
		return
	}
	node := found.value
	first, last := node.pos.offset, node.end.offset
	text := refactor.begin_text(plan, file, start, end)
	if is_typing_needed(found, value, usage.session, file, path) {
		write_typed(&text, found, value, file, start, path)
	} else {
		if place, is_needless := pointed_to(usage.session, file, path, node); is_needless {
			node = place
			first, last = node.pos.offset, node.end.offset
		}
		parenthesized := refactor.needs_parentheses(file.text, path, node)
		if parenthesized {
			refactor.write(&text, "(")
		}
		write_code(&text, found, file, start, first, last)
		if parenthesized {
			refactor.write(&text, ")")
		}
	}
	refactor.finish_text(&text)
}

@(private = "file")
pointed_to :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node, value: ^ast.Expr) -> (place: ^ast.Expr, ok: bool) {
	if len(path) < 2 {
		return
	}
	selector := path[len(path) - 2].derived.(^ast.Selector_Expr) or_return
	address := value.derived.(^ast.Unary_Expr) or_return
	if cast(^ast.Node)selector.expr != path[len(path) - 1] || address.op.kind != .And {
		return
	}
	#partial switch operand in address.expr.derived {
	case ^ast.Ident, ^ast.Selector_Expr:
		return address.expr, true
	case ^ast.Index_Expr:
		type := sema.base_type(sema.type_of_expression(session, file, operand.expr))
		if type == nil {
			return
		}
		#partial switch _ in type.variant {
		case sema.Array, sema.Slice, sema.Dynamic_Array:
			return address.expr, true
		}
	}
	return
}

@(private = "file")
write_code :: proc(text: ^refactor.Text, found: ^Inlining, file: ^syntax.File, at, start, end: int) {
	if file.path == found.file.path {
		refactor.copy_code(text, found.file, start, end)
		return
	}
	if problem, failed := refactor.copy_qualified(text, found.session, found.file, start, end, file, at).?; failed {
		refactor.refuse(found.plan, problem)
	}
}

@(private = "file")
is_typing_needed :: proc(found: ^Inlining, value: ^Value_Info, session: ^sema.Session, file: ^syntax.File, path: []^ast.Node) -> bool {
	if !found.declaration.is_mutable && found.declaration.type == nil {
		return false
	}
	if !value.is_dependent && value.own_type == value.type {
		return false
	}
	if value.is_dependent && is_asked_for_its_type(path) {
		return true
	}
	return !is_typed_by_place({found, value, session, file}, path)
}

@(private = "file")
is_asked_for_its_type :: proc(path: []^ast.Node) -> bool {
	for i := len(path) - 2; i >= 0; i -= 1 {
		#partial switch parent in path[i].derived {
		case ^ast.Paren_Expr, ^ast.Unary_Expr, ^ast.Binary_Expr, ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr:
		case ^ast.Call_Expr:
			callee := parent.expr.derived.(^ast.Ident) or_else nil
			return callee != nil && callee.name == "type_of"
		case:
			return false
		}
	}
	return false
}

@(private = "file")
write_typed :: proc(text: ^refactor.Text, found: ^Inlining, value: ^Value_Info, file: ^syntax.File, at: int, path: []^ast.Node) {
	node := found.value
	first, last := node.pos.offset, node.end.offset
	type := found.declaration.type
	write_the_type :: proc(text: ^refactor.Text, found: ^Inlining, value: ^Value_Info, file: ^syntax.File, at: int) {
		if type := found.declaration.type; type != nil {
			write_code(text, found, file, at, type.pos.offset, type.end.offset)
		} else {
			refactor.write(text, value.default_name)
		}
	}
	if type == nil && value.default_name == "" {
		refactor.refuse(found.plan, "the type it needs is not written")
		return
	}
	is_braced := refactor.is_in_header(path)
	#partial switch literal in node.derived {
	case ^ast.Implicit_Selector_Expr:
		write_the_type(text, found, value, file, at)
		write_code(text, found, file, at, first, last)
		return
	case ^ast.Comp_Lit:
		if literal.type == nil {
			refactor.write(text, "(" if is_braced else "")
			write_the_type(text, found, value, file, at)
			write_code(text, found, file, at, first, last)
			refactor.write(text, ")" if is_braced else "")
			return
		}
	case ^ast.Auto_Cast:
		first, last = literal.expr.pos.offset, literal.expr.end.offset
	}
	written := type != nil ? value.declared : value.default_name
	is_wrapped := strings.contains_any(written, "[^# ") || strings.has_prefix(written, "proc") || strings.has_prefix(written, "struct") || strings.has_prefix(written, "union")
	if is_wrapped {
		refactor.write(text, "(")
	}
	write_the_type(text, found, value, file, at)
	refactor.write(text, ")(" if is_wrapped else "(")
	write_code(text, found, file, at, first, last)
	refactor.write(text, ")")
}

@(private = "file")
capture_problem :: proc(found: ^Inlining, value: ^Value_Info, usage: ^usages.Usage, at: int) -> refactor.Reason {
	if os.dir(usage.file.path) != os.dir(found.file.path) {
		return nil
	}
	for needed in value.needed {
		if needed.is_only_such || needed.is_import && usage.file.path != found.file.path {
			continue
		}
		meant := sema.name_in_the_way(usage.session, usage.file, at, needed.name)
		if meant == nil || !sema.is_target(usage.session, meant, needed.target) && !sema.is_target(usage.session, meant, found.target) {
			return fmt.aprintf("'%s' means something else in %s", needed.name, refactor.place_of(found.plan.search, usage.file, at))
		}
	}
	return nil
}

@(private = "file")
constant_problem :: proc(found: ^Inlining, value: ^Value_Info, session: ^sema.Session, file: ^syntax.File, usage_path: []^ast.Node, others: []^ast.Node) -> refactor.Reason {
	path := usage_path
	for len(path) > 1 {
		if _, is_paren := path[len(path) - 2].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		path = path[:len(path) - 1]
	}
	if len(path) < 2 {
		return nil
	}
	node := path[len(path) - 1]
	if value.constant != nil {
		if reason := range_problem(found, value.constant, session, file, path[len(path) - 2], node); reason != nil {
			return reason
		}
	}
	if value.is_constant_compound {
		if holder, is_slice := path[len(path) - 2].derived.(^ast.Slice_Expr); is_slice && holder.expr == node {
			return "a constant cannot be sliced"
		}
	}
	if !found.declaration.is_mutable {
		return nil
	}
	if value.is_constant_compound {
		if holder, is_index := path[len(path) - 2].derived.(^ast.Index_Expr); is_index && holder.expr == node && !refactor.is_constant(found.found, holder.index) {
			return "a constant cannot be indexed with a variable"
		}
	}
	if value.constant != nil && refactor.folds_when_constant(session, file, path, value.constant, others) {
		return computed_problem(found, value, session, file, path, others)
	}
	return nil
}

@(private = "file")
computed_problem :: proc(found: ^Inlining, value: ^Value_Info, session: ^sema.Session, file: ^syntax.File, path: []^ast.Node, others: []^ast.Node) -> refactor.Reason {
	FOLDED :: "the compiler would compute the expression around it as a constant, which it does not do with the variable"
	result, at, is_same := refactor.compute_around(session, file, path, value.constant, value.kind, value.default_name, others)
	if !is_same || at == len(path) - 1 {
		return FOLDED
	}
	if at == 0 {
		return nil
	}
	if reason := range_problem(found, result, session, file, path[at - 1], path[at]); reason != nil {
		return reason
	}
	return FOLDED if refactor.folds_when_constant(session, file, path[:at + 1], result, others) else nil
}

@(private = "file")
range_problem :: proc(found: ^Inlining, constant: sema.Value, session: ^sema.Session, file: ^syntax.File, parent, node: ^ast.Node) -> refactor.Reason {
	number, is_integer := constant.(i128)
	#partial switch holder in parent.derived {
	case ^ast.Binary_Expr:
		#partial switch holder.op.kind {
		case .Quo, .Mod, .Mod_Mod:
			if holder.right == node && found.declaration.is_mutable && is_zero(constant) {
				return "the compiler refuses a division by zero"
			}
		}
	case ^ast.Index_Expr:
		if is_integer && holder.index == node && found.declaration.is_mutable {
			return index_problem(session, file, holder.expr, number, false)
		}
	case ^ast.Slice_Expr:
		if is_integer && holder.expr != node && found.declaration.is_mutable {
			if problem, failed := index_problem(session, file, holder.expr, number, true).?; failed {
				return problem
			}
			other := holder.high if holder.low == node else holder.low
			if other != nil {
				if operand, ok := sema.operand_of_expression(session, file, other); ok && operand.mode == .Constant {
					return "the compiler checks the bounds of a slice with constants"
				}
			}
		}
	}
	return nil
}

@(private = "file")
index_problem :: proc(session: ^sema.Session, file: ^syntax.File, indexed: ^ast.Expr, number: i128, is_bound: bool) -> refactor.Reason {
	if number < 0 {
		return fmt.aprintf("the index %d is out of range", number)
	}
	count := i128(-1)
	if operand, ok := sema.operand_of_expression(session, file, indexed); ok && operand.mode == .Constant {
		if text, is_string := operand.value.(string); is_string {
			count = i128(len(text))
		}
	}
	if type := sema.base_type(sema.type_of_expression(session, file, indexed)); type != nil {
		if array, is_array := type.variant.(sema.Array); is_array {
			count = i128(array.count)
		}
	}
	if count >= 0 && (number > count || !is_bound && number == count) {
		return fmt.aprintf("the index %d is out of range", number)
	}
	return nil
}

@(private = "file")
is_zero :: proc(value: sema.Value) -> bool {
	#partial switch number in value {
	case i128:
		return number == 0
	case f64:
		return number == 0
	}
	return false
}

@(private = "file")
is_constant_compound :: proc(found: ^refactor.Scan, node: ^ast.Node) -> bool {
	#partial switch value in node.derived {
	case ^ast.Comp_Lit:
		for element in value.elems {
			part := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				part = pair.value
			}
			if !refactor.is_constant(found, part) && !is_constant_compound(found, part) {
				return false
			}
		}
		return true
	}
	return false
}
