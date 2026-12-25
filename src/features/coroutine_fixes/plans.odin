package coroutine_fixes

import "../../index"
import "../../refactor"
import "../../sema"
import "../../syntax"
import "../../usages"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

@(private = "file")
CHANGES :: bit_set[usages.Role]{.Write, .Read_Write, .Address}

@(private)
plan_deferred :: proc(fix: ^Fix) -> bool {
	path := path_to(fix, fix.finding.start, fix.finding.end)
	if len(path) < 2 {
		return false
	}
	deferred := path[len(path) - 1].derived.(^ast.Defer_Stmt) or_return
	statement := deferred.stmt.derived.(^ast.Expr_Stmt) or_return
	call := ast.unparen_expr(statement.expr).derived.(^ast.Call_Expr) or_return
	callee := callee_of(fix, call) or_return
	if is_release(callee) {
		return plan_owned_memory(fix, call, path)
	}
	return plan_cleanup(fix, call, callee, path)
}

@(private = "file")
plan_owned_memory :: proc(fix: ^Fix, release: ^ast.Call_Expr, path: []^ast.Node) -> bool {
	if len(release.args) != 1 || !is_in_block(path) {
		return false
	}
	variable := release.args[0].derived.(^ast.Ident) or_return
	value, declaration := value_of(fix, variable) or_return
	if is_repeated(fix, declaration) || is_replaced(fix, variable) {
		return false
	}
	allocation := value.derived.(^ast.Call_Expr) or_return
	callee := callee_of(fix, allocation) or_return
	name := give_allocator(fix, allocation, callee) or_return
	refactor.remove_lines(&fix.plan, fix.file, fix.finding.start, fix.finding.end)
	fix.title = strings.concatenate({"Allocate '", variable.name, "' with '", name, ".allocator()' instead"})
	return true
}

@(private = "file")
plan_cleanup :: proc(fix: ^Fix, call: ^ast.Call_Expr, callee: Callee, path: []^ast.Node) -> bool {
	if len(path) < 3 || callee.signature == nil || callee.symbol == nil {
		return false
	}
	_ = path[len(path) - 2].derived.(^ast.Block_Stmt) or_return
	_ = path[len(path) - 3].derived.(^ast.Proc_Lit) or_return
	signature := callee.signature
	is_plain := signature.convention == "" || signature.convention == "odin"
	if !is_plain || signature.is_generic || signature.is_variadic || len(signature.results) > 0 || len(signature.parameters) != len(call.args) || len(call.args) > 1 {
		return false
	}
	if len(call.args) == 1 && !is_fixed_pointer(fix, call.args[0]) {
		return false
	}
	on_exit := find_declared(fix, fix.library, "on_exit") or_return
	name, reason := refactor.package_alias(&fix.plan, fix.file, fix.library)
	if reason != nil {
		return false
	}
	text := refactor.begin_text(&fix.plan, fix.file, fix.finding.start, fix.finding.end)
	refactor.write(&text, name, ".")
	refactor.refer(&text, "on_exit", on_exit)
	refactor.write(&text, "(")
	start, end := syntax.extent_of(call.expr)
	refactor.copy_code(&text, fix.file, start, end)
	if len(call.args) == 1 {
		refactor.write(&text, ", ")
		start, end = syntax.extent_of(call.args[0])
		refactor.copy_code(&text, fix.file, start, end)
	}
	refactor.write(&text, ")")
	refactor.finish_text(&text)
	fix.title = strings.concatenate({"Use '", name, ".on_exit' to run this when the coroutine ends"})
	return true
}

@(private)
plan_reused :: proc(fix: ^Fix) -> bool {
	path := path_to(fix, fix.finding.start, fix.finding.end)
	if len(path) == 0 {
		return false
	}
	value := path[len(path) - 1]
	if variable, is_variable := value.derived.(^ast.Ident); is_variable {
		value, _ = value_of(fix, variable) or_return
	}
	call := value.derived.(^ast.Call_Expr) or_return
	callee := callee_of(fix, call) or_return
	name := ""
	if printed, is_print := lasting_print(callee); is_print {
		lasting := find_declared(fix, callee.directory, printed) or_return
		written := call.expr
		if selector, is_selector := written.derived.(^ast.Selector_Expr); is_selector {
			written = selector.field
		}
		start, end := syntax.extent_of(written)
		text := refactor.begin_text(&fix.plan, fix.file, start, end)
		refactor.refer(&text, printed, lasting)
		refactor.finish_text(&text)
		name = add_allocator(fix, call, is_named = true) or_return
	} else {
		given := temporary_allocator_in(call) or_return
		start, end := syntax.extent_of(given)
		text := refactor.begin_text(&fix.plan, fix.file, start, end)
		name = write_allocator(fix, &text) or_return
		refactor.finish_text(&text)
	}
	fix.title = strings.concatenate({"Allocate with '", name, ".allocator()' instead"})
	return true
}

@(private)
plan_release :: proc(fix: ^Fix) -> bool {
	path := path_to(fix, fix.finding.start, fix.finding.end)
	if len(path) < 3 {
		return false
	}
	call := path[len(path) - 1].derived.(^ast.Call_Expr) or_return
	callee := callee_of(fix, call) or_return
	if len(call.args) != 1 || !is_name(call.args[0]) {
		return false
	}
	_ = path[len(path) - 2].derived.(^ast.Expr_Stmt) or_return
	removed := path[:len(path) - 1]
	if len(removed) > 2 {
		_, is_deferred := removed[len(removed) - 2].derived.(^ast.Defer_Stmt)
		if is_deferred {
			removed = removed[:len(removed) - 1]
		} else if block, is_block := removed[len(removed) - 2].derived.(^ast.Block_Stmt); is_block && len(block.stmts) == 1 {
			if _, is_deferred_block := removed[len(removed) - 3].derived.(^ast.Defer_Stmt); is_deferred_block {
				removed = removed[:len(removed) - 2]
			}
		}
	}
	if !is_in_block(removed) {
		return false
	}
	start, end := syntax.extent_of(removed[len(removed) - 1])
	refactor.remove_lines(&fix.plan, fix.file, start, end)
	fix.title = strings.concatenate({"Remove '", callee.name, "'"})
	return true
}

@(private = "file")
Callee :: struct {
	name:      string,
	directory: string,
	symbol:    ^sema.Symbol,
	signature: ^sema.Procedure,
}

@(private = "file")
callee_of :: proc(fix: ^Fix, call: ^ast.Call_Expr) -> (callee: Callee, ok: bool) {
	candidates, group := sema.callees_of(fix.session, fix.file, call)
	if len(candidates) != 1 {
		return
	}
	callee.symbol = sema.procedure_symbol(fix.session, candidates[0].symbol)
	if callee.symbol == nil || callee.symbol.package_ == nil {
		return
	}
	callee.name = group.name if group != nil else callee.symbol.name
	callee.directory = callee.symbol.package_.directory
	if type := sema.base_type(candidates[0].type); type != nil {
		callee.signature, _ = &type.variant.(sema.Procedure)
	}
	return callee, true
}

@(private = "file")
is_release :: proc(callee: Callee) -> bool {
	return os.base(callee.directory) == "runtime" && (callee.name == "delete" || callee.name == "free")
}

@(private = "file")
lasting_print :: proc(callee: Callee) -> (name: string, ok: bool) {
	switch {
	case os.base(callee.directory) != "fmt":
		return
	case strings.has_prefix(callee.name, "tprint"):
		return strings.concatenate({"a", callee.name[len("t"):]}), true
	case strings.has_prefix(callee.name, "ctprint"):
		return strings.concatenate({"ca", callee.name[len("ct"):]}), true
	}
	return
}

@(private = "file")
path_to :: proc(fix: ^Fix, start, end: int) -> []^ast.Node {
	path := sema.path_in(fix.session, fix.file, start)
	#reverse for node, i in path {
		if first, last := syntax.extent_of(node); first == start && last == end {
			return path[:i + 1]
		}
	}
	return nil
}

@(private = "file")
is_in_block :: proc(path: []^ast.Node) -> bool {
	if len(path) < 2 {
		return false
	}
	#partial switch _ in path[len(path) - 2].derived {
	case ^ast.Block_Stmt, ^ast.Case_Clause:
		return true
	}
	return false
}

@(private = "file")
is_name :: proc(expression: ^ast.Expr) -> bool {
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return true
	case ^ast.Selector_Expr:
		return is_name(node.expr)
	}
	return false
}

@(private = "file")
value_of :: proc(fix: ^Fix, variable: ^ast.Ident) -> (value: ^ast.Expr, declaration: ^ast.Value_Decl, ok: bool) {
	name := refactor.name_at(fix.found, variable.pos.offset)
	if name == nil || !name.is_local || name.written.kind != .Variable {
		return
	}
	#reverse for node in sema.path_in(fix.session, fix.file, name.target.offset) {
		candidate := node.derived.(^ast.Value_Decl) or_continue
		for declared, i in candidate.names {
			if declared.pos.offset != name.target.offset {
				continue
			}
			if len(candidate.values) == len(candidate.names) || i == 0 && len(candidate.values) == 1 {
				return ast.unparen_expr(candidate.values[i]), candidate, true
			}
		}
		return
	}
	return
}

@(private = "file")
is_repeated :: proc(fix: ^Fix, declaration: ^ast.Value_Decl) -> bool {
	#reverse for node in sema.path_in(fix.session, fix.file, declaration.pos.offset) {
		#partial switch _ in node.derived {
		case ^ast.For_Stmt, ^ast.Range_Stmt:
			return true
		case ^ast.Proc_Lit:
			return false
		}
	}
	return false
}

@(private = "file")
is_replaced :: proc(fix: ^Fix, variable: ^ast.Ident) -> bool {
	changes := CHANGES
	name := refactor.name_at(fix.found, variable.pos.offset)
	if type := sema.base_type(sema.type_of(fix.session, name.written)); type != nil {
		#partial switch _ in type.variant {
		case sema.Dynamic_Array, sema.Map:
			changes -= {.Address}
		}
	}
	return is_changed(fix, name.target, changes)
}

@(private = "file")
is_changed :: proc(fix: ^Fix, target: sema.Target, changes: bit_set[usages.Role]) -> bool {
	for name in fix.found.names {
		if name.has_target && name.target == target && name.role in changes {
			return true
		}
	}
	return false
}

@(private = "file")
is_fixed_pointer :: proc(fix: ^Fix, argument: ^ast.Expr) -> bool {
	pointer := argument
	if taken, is_taken := argument.derived.(^ast.Unary_Expr); is_taken && taken.op.kind == .And {
		selector := taken.expr.derived.(^ast.Selector_Expr) or_return
		pointer = selector.expr
	}
	ident := pointer.derived.(^ast.Ident) or_return
	type := sema.base_type(sema.type_of_expression(fix.session, fix.file, ident))
	if type == nil {
		return false
	}
	_ = type.variant.(sema.Pointer) or_return
	name := refactor.name_at(fix.found, ident.pos.offset)
	return name != nil && name.is_local && !is_changed(fix, name.target, CHANGES)
}

@(private = "file")
temporary_allocator_in :: proc(call: ^ast.Call_Expr) -> (given: ^ast.Expr, ok: bool) {
	for argument in call.args {
		value := argument
		if pair, is_pair := argument.derived.(^ast.Field_Value); is_pair {
			value = pair.value
		}
		selector := value.derived.(^ast.Selector_Expr) or_continue
		implicit := selector.expr.derived.(^ast.Implicit) or_continue
		if implicit.tok.kind == .Context && selector.field != nil && selector.field.name == "temp_allocator" {
			return value, true
		}
	}
	return
}

@(private = "file")
give_allocator :: proc(fix: ^Fix, call: ^ast.Call_Expr, callee: Callee) -> (library_name: string, ok: bool) {
	if callee.signature == nil {
		return
	}
	parameters := callee.signature.parameters
	place, has_place := slice.linear_search_proc(parameters, proc(parameter: ^sema.Symbol) -> bool {
		return parameter.name == "allocator"
	})
	if !has_place {
		return
	}
	is_named := callee.signature.is_variadic || len(call.args) != place
	for argument, i in call.args {
		name := ""
		if pair, is_pair := argument.derived.(^ast.Field_Value); is_pair {
			is_named = true
			if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
				name = ident.name
			}
		}
		is_positional := name == "" && !callee.signature.is_variadic
		if name == "allocator" || is_positional && sema.parameter_position(callee.signature, "", i) == place {
			return
		}
	}
	return add_allocator(fix, call, is_named)
}

@(private = "file")
add_allocator :: proc(fix: ^Fix, call: ^ast.Call_Expr, is_named: bool) -> (library_name: string, ok: bool) {
	at := call.open.offset + 1
	if len(call.args) > 0 {
		at = syntax.last_offset(call.args[len(call.args) - 1])
	}
	text := refactor.begin_text(&fix.plan, fix.file, at, at)
	refactor.write(&text, ", " if len(call.args) > 0 else "", "allocator = " if is_named else "")
	library_name = write_allocator(fix, &text) or_return
	refactor.finish_text(&text)
	return library_name, true
}

@(private = "file")
write_allocator :: proc(fix: ^Fix, text: ^refactor.Text) -> (library_name: string, ok: bool) {
	allocator := find_declared(fix, fix.library, "allocator") or_return
	name, reason := refactor.package_alias(&fix.plan, fix.file, fix.library)
	if reason != nil {
		return
	}
	refactor.write(text, name, ".")
	refactor.refer(text, "allocator", allocator)
	refactor.write(text, "()")
	return name, true
}

@(private = "file")
find_declared :: proc(fix: ^Fix, directory, name: string) -> (target: sema.Target, ok: bool) {
	for declaration in index.declarations_in_package(fix.search.view.index, directory) {
		if declaration.name == name && .File_Private not_in declaration.flags && .Package_Private not_in declaration.flags {
			return {declaration.path, declaration.name_start}, true
		}
	}
	return
}
