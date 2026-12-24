package variables

import "../../refactor"
import "../../sema"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:math"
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
	constant:     sema.Value,
	needed:       []Needed,
	effects:      refactor.Effects,
}

@(private = "file")
Needed :: struct {
	name:      string,
	target:    sema.Target,
	is_import: bool,
}

@(private)
value_info :: proc(found: ^Inlining) -> (info: Value_Info) {
	session, file := found.session, found.file
	value := ast.unparen_expr(found.value)
	found.value = value
	start, end := value.pos.offset, value.end.offset
	info.default_name, info.is_dependent = context_dependence(session, found.found, value)
	if ident, is_ident := value.derived.(^ast.Ident); is_ident && ident.name == "nil" {
		info.is_dependent = true
	}
	if type := found.declaration.type; type != nil {
		info.declared = file.text[type.pos.offset:type.end.offset]
	}
	if symbol := sema.find_target(session, found.target); symbol != nil {
		info.type = sema.text_of_type(session, sema.type_of(session, symbol))
	}
	info.own_type = sema.text_of_type(session, sema.default_type(sema.type_between(session, file, start, end)))
	info.constant = sema.value_between(session, file, start, end)
	info.effects = refactor.effects_of(found.found, value)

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
				append(&needed, Needed{file.text[name.start:name.end], name.target, is_import})
			}
		}
	}
	info.needed = needed[:]
	return
}

@(private)
local_problem :: proc(found: ^Inlining, value: ^Value_Info, uses: []usages.Usage) -> refactor.Reason {
	if value.effects.runs_later != "" {
		return runs_later_reason(value.effects.runs_later)
	}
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
		if reason := refactor.changes_before_use(found.found, effects, found.declaration.end.offset - 1, usage.path); reason != "" {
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
	for node in usage.path[at + 1:] {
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
			if !is_declaration || other.calls != "" || other.leaves != "" || other.reads_memory {
				return "its value has effects, and there is code in between that may depend on when they happen"
			}
		}
		is_between ||= cast(^ast.Node)between == found.path[at]
	}
	for i in at ..< len(usage.path) - 1 {
		if reason := earlier_parts_problem(found.found, value.effects, usage.path[i], usage.path[i + 1]); reason != nil {
			return reason
		}
	}
	if reason := refactor.changes_between(found.found, value.effects, found.declaration.end.offset - 1, usage.start); reason != "" {
		return reason
	}
	return nil
}

@(private)
write_use :: proc(found: ^Inlining, value: ^Value_Info, usage: ^usages.Usage) {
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
	source, file := found.file, usage.file
	if problem, failed := capture_problem(found, value, usage, start).?; failed {
		refactor.refuse(plan, problem)
		return
	}
	if problem, failed := constant_problem(found, value, usage.session, file, path).?; failed {
		refactor.refuse(plan, problem)
		return
	}
	node := found.value
	first, last := node.pos.offset, node.end.offset
	text := refactor.begin_text(plan, file, start, end)
	if is_typing_needed(found, value, usage.session, file, path) {
		write_typed(&text, found, value, file, start)
	} else {
		parenthesized := refactor.needs_parentheses(file.text, path, node, source.text)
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
	expected := expected_at_use(session, file, path)
	if expected != nil && value.default_name == value.type && !fits_default(expected, value.default_name) {
		expected = nil
	}
	if expected != nil && !is_open_type(expected) {
		return sema.text_of_type(session, expected, context.temp_allocator) != value.type
	}
	return !value.is_dependent || value.default_name != value.type
}

@(private = "file")
expected_at_use :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node) -> ^sema.Type {
	node := path[len(path) - 1]
	if len(path) > 1 {
		if index, is_index := path[len(path) - 2].derived.(^ast.Index_Expr); is_index && index.index == cast(^ast.Expr)node {
			return key_type(sema.type_between(session, file, index.expr.pos.offset, index.expr.end.offset))
		}
	}
	start, end := node.pos.offset, node.end.offset
	expected := sema.expected_between(session, file, start, end)
	return expected if expected != nil else sema.expected_type_at(session, file, start)
}

@(private = "file")
write_typed :: proc(text: ^refactor.Text, found: ^Inlining, value: ^Value_Info, file: ^syntax.File, at: int) {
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
	#partial switch literal in node.derived {
	case ^ast.Implicit_Selector_Expr:
		write_the_type(text, found, value, file, at)
		write_code(text, found, file, at, first, last)
		return
	case ^ast.Comp_Lit:
		if literal.type == nil {
			write_the_type(text, found, value, file, at)
			write_code(text, found, file, at, first, last)
			return
		}
	case ^ast.Auto_Cast:
		first, last = literal.expr.pos.offset, literal.expr.end.offset
	}
	written := type != nil ? value.declared : value.default_name
	is_wrapped := strings.has_prefix(written, "^") || strings.has_prefix(written, "[^]") || strings.has_prefix(written, "proc") || strings.has_prefix(written, "#")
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
		if needed.is_import && usage.file.path != found.file.path {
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
constant_problem :: proc(found: ^Inlining, value: ^Value_Info, session: ^sema.Session, file: ^syntax.File, usage_path: []^ast.Node) -> refactor.Reason {
	if value.constant == nil || len(usage_path) < 2 {
		return nil
	}
	path := usage_path
	node := path[len(path) - 1]
	for len(path) > 1 {
		if _, is_paren := path[len(path) - 2].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		path = path[:len(path) - 1]
		node = path[len(path) - 1]
	}
	parent := path[len(path) - 2]
	number, is_integer := value.constant.(i128)
	#partial switch holder in parent.derived {
	case ^ast.Index_Expr:
		if holder.expr == node {
			if operand, ok := sema.operand_between(session, file, holder.index.pos.offset, holder.index.end.offset); found.declaration.is_mutable && (!ok || operand.mode != .Constant) {
				return "a constant cannot be indexed with a variable"
			}
		} else if is_integer {
			type := sema.base_type(sema.type_between(session, file, holder.expr.pos.offset, holder.expr.end.offset))
			if type != nil {
				if array, is_array := type.variant.(sema.Array); is_array && (number < 0 || number >= i128(array.count)) {
					return fmt.aprintf("the index %d is out of range", number)
				}
			}
		}
	case ^ast.Binary_Expr:
		#partial switch holder.op.kind {
		case .Quo, .Mod, .Mod_Mod:
			if holder.right == node && is_zero(value.constant) {
				return "the compiler refuses a division by zero"
			}
		}
		if found.declaration.is_mutable {
			return folded_problem(found, value, session, file, holder, node)
		}
	case ^ast.Call_Expr:
		if found.declaration.is_mutable && len(holder.args) == 1 && holder.args[0] == node {
			return conversion_problem(value.constant, sema.type_between(session, file, holder.pos.offset, holder.end.offset))
		}
	case ^ast.Type_Cast:
		if found.declaration.is_mutable {
			return conversion_problem(value.constant, sema.type_between(session, file, holder.pos.offset, holder.end.offset))
		}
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
integer_limits :: proc(type: ^sema.Type) -> (lowest, highest: i128, ok: bool) {
	base := sema.base_type(type)
	if base == nil {
		return
	}
	basic := base.variant.(sema.Basic) or_return
	if basic.size <= 0 || basic.size > 8 || !is_integer_name(basic.name) {
		return
	}
	bits := uint(basic.size * 8)
	if basic.name[0] == 'u' || basic.name == "byte" {
		return 0, i128(1) << bits - 1, true
	}
	return -(i128(1) << (bits - 1)), i128(1) << (bits - 1) - 1, true
}

@(private = "file")
is_integer_name :: proc(name: string) -> bool {
	switch name {
	case "byte", "int", "uint", "uintptr", "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64":
		return true
	}
	return false
}

@(private = "file")
conversion_problem :: proc(value: sema.Value, type: ^sema.Type) -> refactor.Reason {
	lowest, highest, is_limited := integer_limits(type)
	if !is_limited {
		return nil
	}
	#partial switch number in value {
	case i128:
		if number < lowest || number > highest {
			return "the compiler refuses to convert a constant that does not fit"
		}
	case f64:
		if number != math.trunc(number) || number < f64(lowest) || number > f64(highest) {
			return "the compiler refuses to convert a constant that does not fit"
		}
	}
	return nil
}

@(private = "file")
folded_problem :: proc(found: ^Inlining, value: ^Value_Info, session: ^sema.Session, file: ^syntax.File, binary: ^ast.Binary_Expr, node: ^ast.Node) -> refactor.Reason {
	other := binary.right if binary.left == node else binary.left
	operand, is_known := sema.operand_between(session, file, other.pos.offset, other.end.offset)
	if !is_known || operand.mode != .Constant {
		return nil
	}
	first, has_first := value.constant.(i128)
	second, has_second := operand.value.(i128)
	if !has_first || !has_second {
		return nil
	}
	if binary.left != node {
		first, second = second, first
	}
	result: i128
	#partial switch binary.op.kind {
	case .Add:
		result = first + second
	case .Sub:
		result = first - second
	case .Mul:
		result = first * second
	case:
		return nil
	}
	lowest, highest, is_limited := integer_limits(sema.type_between(session, file, binary.pos.offset, binary.end.offset))
	if is_limited && (result < lowest || result > highest) {
		return "the compiler would compute a constant that does not fit"
	}
	return nil
}
