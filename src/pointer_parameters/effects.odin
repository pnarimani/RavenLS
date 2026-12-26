package pointer_parameters

import "../callers"
import "../index"
import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

@(private)
Effect :: struct {
	disturbs: bool,
	stores:   u64,
	grows:    u64,
}

@(private)
Analysis :: struct {
	odin_root: string,
	summaries: map[sema.Target]Effect,
	running:   [dynamic]Frame,
}

@(private)
Frame :: struct {
	target:      sema.Target,
	effect:      Effect,
	is_reentered: bool,
	is_limited:   bool,
	depends_on:   int,
}

@(private = "file")
MAX_DEPTH :: 64

@(private)
Body :: struct {
	analysis:   ^Analysis,
	session:    ^sema.Session,
	file:       ^syntax.File,
	literal:    ^ast.Proc_Lit,
	block:      ^ast.Stmt,
	parameters: []int,
	borrowing:  map[^sema.Symbol]bool,
}

@(private)
has_effect :: proc(effect: Effect) -> bool {
	return effect != {}
}

@(private)
combine :: proc(first, second: Effect) -> Effect {
	return {first.disturbs || second.disturbs, first.stores | second.stores, first.grows | second.grows}
}

@(private)
body_of :: proc(analysis: ^Analysis, session: ^sema.Session, file: ^syntax.File, literal: ^ast.Proc_Lit) -> (body: ^Body, ok: bool) {
	if literal.body == nil || !sema.resolve_between(session, file, literal.pos.offset, literal.end.offset) {
		return
	}
	bodies := sema.bodies_in(session, file)
	block := bodies.find(bodies.data, file, literal) if syntax.is_body_skipped(file, literal) else literal.body
	body = new(Body)
	body^ = {analysis = analysis, session = session, file = file, literal = literal, block = block, borrowing = make(map[^sema.Symbol]bool)}
	parameters := make([dynamic]int)
	for parameter in callers.parameters_of(literal) {
		ident := callers.identifier_of(parameter.ident)
		append(&parameters, ident.pos.offset if ident != nil else -1)
	}
	body.parameters = parameters[:]
	note_borrowing(body)
	return body, true
}

@(private)
effects_in :: proc(body: ^Body, node: ^ast.Node) -> Effect {
	Search :: struct {
		body:   ^Body,
		effect: Effect,
	}
	search := Search{body = body}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			search := (^Search)(visitor.data)
			if search.effect.disturbs {
				return nil
			}
			if _, is_nested := node.derived.(^ast.Proc_Lit); is_nested {
				return nil
			}
			search.effect = combine(search.effect, effect_of(search.body, node))
			return visitor
		},
	}
	if node != nil {
		syntax.walk_with_bodies(&visitor, body.file, node, sema.bodies_in(body.session, body.file))
	}
	return search.effect
}

@(private)
effect_of :: proc(body: ^Body, node: ^ast.Node) -> (effect: Effect) {
	#partial switch value in node.derived {
	case ^ast.Call_Expr:
		return call_effect(body, value)
	case ^ast.Selector_Call_Expr:
		return {disturbs = true}
	case ^ast.Assign_Stmt:
		for target in value.lhs {
			effect = combine(effect, assignment_effect(body, target))
		}
	case ^ast.Range_Stmt:
		for name in value.vals {
			if name != nil && is_reference(name) {
				effect = combine(effect, reference_effect(body, value.expr))
			}
		}
	case ^ast.Type_Switch_Stmt:
		if tag, is_assignment := value.tag.derived.(^ast.Assign_Stmt); is_assignment && len(tag.lhs) > 0 && is_reference(tag.lhs[0]) {
			effect = reference_effect(body, tag.rhs[0])
		}
	}
	return
}

@(private)
is_reference :: proc(name: ^ast.Expr) -> bool {
	unary, is_unary := name.derived.(^ast.Unary_Expr)
	return is_unary && unary.op.kind == .And
}

@(private)
assignment_effect :: proc(body: ^Body, target: ^ast.Expr) -> Effect {
	if ident, is_ident := ast.unparen_expr(target).derived.(^ast.Ident); is_ident && ident.name == "_" {
		return {}
	}
	return write_effect(body, target, 0, .Store)
}

@(private)
reference_effect :: proc(body: ^Body, ranged: ^ast.Expr) -> Effect {
	type := type_of(body, ranged)
	extra := 0 if type != nil && sema.holds_its_parts(type) else 1
	if is_pointer_to_memory_elsewhere(body, ranged) {
		extra = 2
	}
	return write_effect(body, ranged, extra, .Store)
}

@(private = "file")
is_pointer_to_memory_elsewhere :: proc(body: ^Body, expression: ^ast.Node) -> bool {
	type := sema.base_type(type_of(body, expression))
	if type == nil {
		return false
	}
	pointer := type.variant.(sema.Pointer) or_return
	return !sema.holds_its_parts(pointer.element)
}

@(private = "file")
Write :: enum {
	Store,
	Grow,
}

@(private)
type_of :: proc(body: ^Body, expression: ^ast.Node) -> ^sema.Type {
	return sema.type_between(body.session, body.file, expression.pos.offset, expression.end.offset)
}

@(private)
place_of :: proc(body: ^Body, expression: ^ast.Node) -> (holder: ^sema.Symbol, hops: int) {
	storage := sema.storage_of(body.session, body.file, expression)
	current := expression
	walk: for current != nil {
		inner: ^ast.Node
		#partial switch node in current.derived {
		case ^ast.Paren_Expr:
			inner = node.expr
		case ^ast.Selector_Expr:
			if ident, is_ident := node.expr.derived.(^ast.Ident); is_ident {
				if base := sema.symbol_at(body.session, body.file, ident.pos.offset); base != nil && base.kind == .Import {
					break walk
				}
			}
			inner = node.expr
		case ^ast.Index_Expr:
			inner = node.expr
		case ^ast.Matrix_Index_Expr:
			inner = node.expr
		case ^ast.Type_Assertion:
			inner = node.expr
		case ^ast.Slice_Expr:
			inner = node.expr
		case ^ast.Deref_Expr:
			inner = node.expr
		}
		if inner == nil {
			break
		}
		if sema.holding_of(body.session, body.file, current, inner) != .Inside {
			hops += 1
		}
		if _, is_indexed := current.derived.(^ast.Index_Expr); is_indexed && is_pointer_to_memory_elsewhere(body, inner) {
			hops += 1
		}
		current = inner
	}
	if storage.is_through && (hops == 0 || storage.name == nil) {
		hops += 1
	}
	return storage.holder, hops
}

@(private = "file")
parameter_index :: proc(body: ^Body, symbol: ^sema.Symbol) -> (index: int, ok: bool) {
	if symbol.kind != .Parameter || symbol.ident == nil || symbol.file == nil || symbol.file.path != body.file.path {
		return
	}
	at := slice.linear_search(body.parameters, symbol.ident.pos.offset) or_return
	return at, at < 64
}

@(private = "file")
write_effect :: proc(body: ^Body, target: ^ast.Node, extra: int, kind: Write) -> Effect {
	holder, hops := place_of(body, target)
	hops += extra
	if extra == 0 && is_context(target) {
		return {}
	}
	if holder == nil {
		return {disturbs = true}
	}
	if at, is_parameter := parameter_index(body, holder); is_parameter {
		if hops != 1 {
			return {disturbs = true}
		}
		return {stores = 1 << u64(at)} if kind == .Store else {grows = 1 << u64(at)}
	}
	if !sema.is_on_the_stack(holder) || hops > 1 || (hops == 1 || kind == .Grow) && body.borrowing[holder] {
		return {disturbs = true}
	}
	return {}
}

@(private = "file")
is_context :: proc(target: ^ast.Node) -> bool {
	current := target
	for current != nil {
		#partial switch node in current.derived {
		case ^ast.Paren_Expr:
			current = node.expr
		case ^ast.Selector_Expr:
			current = node.expr
		case ^ast.Implicit:
			return node.tok.kind == .Context
		case ^ast.Ident:
			return node.name == "context"
		case:
			return false
		}
	}
	return false
}

@(private = "file")
argument_effect :: proc(body: ^Body, argument: ^ast.Expr, kind: Write) -> Effect {
	bare := ast.unparen_expr(argument)
	if bare == nil {
		return {disturbs = true}
	}
	#partial switch node in bare.derived {
	case ^ast.Unary_Expr:
		if node.op.kind != .And || node.expr == nil {
			return {disturbs = true}
		}
		effect := write_effect(body, node.expr, 0, kind)
		if kind == .Store && effect == {} {
			holder, hops := place_of(body, node.expr)
			type := type_of(body, node.expr)
			if holder != nil && hops == 0 && (type == nil || sema.carries_memory(body.session, type)) {
				return {disturbs = true}
			}
		}
		return effect
	case ^ast.Slice_Expr:
		type := type_of(body, node.expr)
		return write_effect(body, node.expr, 0 if type != nil && sema.holds_its_parts(type) else 1, kind)
	}
	return write_effect(body, bare, 1, kind)
}

@(private)
changes_nothing :: proc(body: ^Body, call: ^ast.Call_Expr) -> bool {
	return call_effect(body, call) == {} && !writes_its_arguments(body, call)
}

@(private = "file")
writes_its_arguments :: proc(body: ^Body, call: ^ast.Call_Expr) -> bool {
	candidates, _ := sema.callees_of(body.session, body.file, call)
	for candidate in candidates {
		symbol := sema.procedure_symbol(body.session, candidate.symbol)
		if symbol == nil {
			return true
		}
		switch known_as(body.analysis, symbol) {
		case .Changes_Nothing:
		case .Fills_Its_First:
			return true
		case .Unknown:
			inner := summary_of(body, symbol)
			if inner.stores | inner.grows != 0 {
				return true
			}
		}
	}
	return false
}

@(private)
call_effect :: proc(body: ^Body, call: ^ast.Call_Expr) -> (effect: Effect) {
	callee := ast.unparen_expr(call.expr)
	if callee == nil {
		return {disturbs = true}
	}
	if _, is_directive := callee.derived.(^ast.Basic_Directive); is_directive {
		return
	}
	if literal, is_literal := callee.derived.(^ast.Proc_Lit); is_literal {
		return outer_effect(literal_effect(body, literal))
	}
	if type := type_of(body, callee); type != nil {
		if symbol := symbol_of(body, callee); symbol != nil && symbol.kind == .Type {
			return
		}
	}
	if symbol := symbol_of(body, callee); symbol != nil {
		#partial switch symbol.kind {
		case .Type:
			return
		}
		builtin := sema.builtin_of(symbol)
		if builtin != .None {
			return {disturbs = builtin == .Intrinsic}
		}
	} else if is_type_expression(callee) {
		return
	}
	candidates, _ := sema.callees_of(body.session, body.file, call)
	if len(candidates) == 0 {
		return {disturbs = true}
	}
	for candidate in candidates {
		effect = combine(effect, candidate_effect(body, call, candidate.symbol))
		if effect.disturbs {
			return
		}
	}
	for argument in callers.read_arguments(body.session, body.file, call) {
		effect = combine(effect, handed_effect(body, argument.value))
	}
	return
}

@(private = "file")
is_type_expression :: proc(expression: ^ast.Expr) -> bool {
	#partial switch _ in expression.derived {
	case ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Map_Type, ^ast.Distinct_Type, ^ast.Bit_Set_Type, ^ast.Matrix_Type, ^ast.Typeid_Type, ^ast.Helper_Type, ^ast.Proc_Type:
		return true
	}
	return false
}

@(private = "file")
symbol_of :: proc(body: ^Body, expression: ^ast.Expr) -> ^sema.Symbol {
	#partial switch node in expression.derived {
	case ^ast.Ident:
		return sema.symbol_at(body.session, body.file, node.pos.offset)
	case ^ast.Selector_Expr:
		if node.field != nil {
			return sema.symbol_at(body.session, body.file, node.field.pos.offset)
		}
	}
	return nil
}

@(private = "file")
handed_effect :: proc(body: ^Body, argument: ^ast.Expr) -> Effect {
	bare := ast.unparen_expr(argument)
	if bare == nil {
		return {}
	}
	if literal, is_literal := bare.derived.(^ast.Proc_Lit); is_literal {
		return outer_effect(literal_effect(body, literal))
	}
	type := sema.base_type(type_of(body, argument))
	if type == nil {
		return {}
	}
	if _, is_procedure := type.variant.(sema.Procedure); !is_procedure {
		return {}
	}
	if symbol := sema.procedure_symbol(body.session, symbol_of(body, bare)); symbol != nil {
		return outer_effect(summary_of(body, symbol))
	}
	return {disturbs = true}
}

@(private = "file")
outer_effect :: proc(inner: Effect) -> Effect {
	return {disturbs = inner != {}}
}

@(private = "file")
literal_effect :: proc(body: ^Body, literal: ^ast.Proc_Lit) -> Effect {
	nested, is_read := body_of(body.analysis, body.session, body.file, literal)
	if !is_read {
		return {disturbs = true}
	}
	return effects_in(nested, nested.block)
}

@(private = "file")
candidate_effect :: proc(body: ^Body, call: ^ast.Call_Expr, candidate: ^sema.Symbol) -> (effect: Effect) {
	symbol := sema.procedure_symbol(body.session, candidate)
	if symbol == nil {
		return {disturbs = true}
	}
	literal := sema.literal_of(symbol) if symbol.node != nil else nil
	switch known_as(body.analysis, symbol) {
	case .Changes_Nothing:
		return
	case .Fills_Its_First:
		if len(call.args) == 0 {
			return {disturbs = true}
		}
		if _, is_named := call.args[0].derived.(^ast.Field_Value); is_named {
			return {disturbs = true}
		}
		return argument_effect(body, call.args[0], .Grow)
	case .Unknown:
	}
	if literal == nil || literal.body == nil || sema.runs_later(body.session, symbol) || is_pause(symbol) {
		return {disturbs = true}
	}
	inner := summary_of(body, symbol)
	effect.disturbs = inner.disturbs
	written := inner.stores | inner.grows
	if written == 0 {
		return
	}
	parameters := callers.parameters_of(literal)
	arguments := callers.read_arguments(body.session, body.file, call)
	for parameter, i in parameters {
		if i >= 64 || written & (1 << u64(i)) == 0 {
			continue
		}
		is_found := false
		for argument in arguments {
			if parameter.is_variadic || argument.count != 1 || callers.parameter_of(parameters, argument) != i {
				continue
			}
			is_found = true
			if inner.stores & (1 << u64(i)) != 0 {
				effect = combine(effect, argument_effect(body, argument.value, .Store))
			}
			if inner.grows & (1 << u64(i)) != 0 {
				effect = combine(effect, argument_effect(body, argument.value, .Grow))
			}
		}
		effect.disturbs ||= !is_found
	}
	return
}

@(private = "file")
is_pause :: proc(symbol: ^sema.Symbol) -> bool {
	if symbol.node == nil {
		return false
	}
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	return is_declaration && index.is_tagged(declaration.attributes[:], index.PAUSES_TAG)
}

@(private)
summary_of :: proc(body: ^Body, symbol: ^sema.Symbol) -> Effect {
	analysis := body.analysis
	target, is_declared := sema.target_of(body.session, symbol, context.temp_allocator)
	file := symbol.file
	literal := sema.literal_of(symbol) if symbol.node != nil else nil
	if !is_declared || file == nil || literal == nil || literal.body == nil {
		return {disturbs = true}
	}
	if known, is_known := analysis.summaries[target]; is_known {
		return known
	}
	for &frame, i in analysis.running {
		if frame.target == target {
			frame.is_reentered = true
			top := &analysis.running[len(analysis.running) - 1]
			top.depends_on = min(top.depends_on, i)
			return frame.effect
		}
	}
	if len(analysis.running) >= MAX_DEPTH {
		for &frame in analysis.running {
			frame.is_limited = true
		}
		return {disturbs = true}
	}
	if is_conditional(body, file, literal) {
		return {disturbs = true}
	}
	target.path = strings.clone(target.path)
	at := len(analysis.running)
	append(&analysis.running, Frame{target = target, depends_on = max(int)})
	found: Effect
	for {
		analysis.running[at].is_reentered = false
		found = walk_callee(body, file, literal)
		if !analysis.running[at].is_reentered || combine(found, analysis.running[at].effect) == analysis.running[at].effect {
			break
		}
		analysis.running[at].effect = combine(found, analysis.running[at].effect)
	}
	frame := pop(&analysis.running)
	found = combine(found, frame.effect)
	is_final := frame.depends_on >= at
	if (is_final || found.disturbs) && !frame.is_limited {
		analysis.summaries[target] = found
	}
	if !is_final {
		top := &analysis.running[at - 1]
		top.depends_on = min(top.depends_on, frame.depends_on)
	}
	return found
}

@(private = "file")
walk_callee :: proc(body: ^Body, file: ^syntax.File, literal: ^ast.Proc_Lit) -> Effect {
	if !sema.resolve_between(body.session, file, literal.pos.offset, literal.end.offset) {
		return {disturbs = true}
	}
	for node in sema.path_in(body.session, file, literal.pos.offset) {
		found := node.derived.(^ast.Proc_Lit) or_continue
		if found.pos.offset != literal.pos.offset {
			continue
		}
		callee, is_read := body_of(body.analysis, body.session, file, found)
		if !is_read {
			break
		}
		return effects_in(callee, callee.block)
	}
	return {disturbs = true}
}

@(private = "file")
TARGET_SUFFIXES := []string{"_windows", "_linux", "_darwin", "_freebsd", "_openbsd", "_netbsd", "_haiku", "_essence", "_js", "_wasi", "_amd64", "_arm64", "_arm32", "_i386", "_wasm32", "_wasm64p32", "_riscv64"}

@(private = "file")
is_conditional :: proc(body: ^Body, file: ^syntax.File, literal: ^ast.Proc_Lit) -> bool {
	for declaration in syntax.tree(file).decls {
		when_, is_when := declaration.derived.(^ast.When_Stmt)
		if is_when && when_.pos.offset <= literal.pos.offset && literal.end.offset <= when_.end.offset {
			return true
		}
	}
	if file.path == body.file.path {
		return false
	}
	name := strings.trim_suffix(os.base(file.path), ".odin")
	for suffix in TARGET_SUFFIXES {
		if strings.has_suffix(name, suffix) {
			return true
		}
	}
	for tag in syntax.tree(file).tags {
		if strings.has_prefix(tag.text, "#+build") {
			return true
		}
	}
	return false
}

@(private = "file")
note_borrowing :: proc(body: ^Body) {
	visitor := ast.Visitor {
		data = body,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			body := (^Body)(visitor.data)
			#partial switch value in node.derived {
			case ^ast.Proc_Lit:
				return nil
			case ^ast.Value_Decl:
				for name, i in value.names {
					if len(value.values) > 0 && (len(value.values) != len(value.names) || !is_fresh(body, value.values[i])) {
						borrow(body, name, name)
					}
				}
			case ^ast.Assign_Stmt:
				for target, i in value.lhs {
					if len(value.rhs) != len(value.lhs) || !is_fresh(body, value.rhs[i]) {
						borrow(body, target, target)
					}
				}
			case ^ast.Range_Stmt:
				for name in value.vals {
					if name != nil {
						borrow(body, name, name)
					}
				}
			case ^ast.Type_Switch_Stmt:
				if tag, is_assignment := value.tag.derived.(^ast.Assign_Stmt); is_assignment {
					for name in tag.lhs {
						borrow(body, name, name)
					}
				}
			}
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, body.file, body.block, sema.bodies_in(body.session, body.file))
}

@(private = "file")
borrow :: proc(body: ^Body, target, typed: ^ast.Expr) {
	name := target
	if reference, is_unary := name.derived.(^ast.Unary_Expr); is_unary && reference.expr != nil {
		name = reference.expr
	}
	holder, hops := place_of(body, name)
	if holder == nil || hops != 0 {
		return
	}
	type := type_of(body, name)
	if type == nil || sema.carries_memory(body.session, type) {
		body.borrowing[holder] = true
	}
}

@(private = "file")
is_fresh :: proc(body: ^Body, value: ^ast.Expr) -> bool {
	bare := ast.unparen_expr(value)
	if bare == nil {
		return false
	}
	#partial switch node in bare.derived {
	case ^ast.Basic_Lit, ^ast.Undef:
		return true
	case ^ast.Ident:
		return node.name == "nil" || node.name == "true" || node.name == "false"
	case ^ast.Comp_Lit:
		for element in node.elems {
			given := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				given = pair.value
			}
			type := type_of(body, given)
			if !is_fresh(body, given) && (type == nil || sema.carries_memory(body.session, type)) {
				return false
			}
		}
		return true
	case ^ast.Call_Expr:
		candidates, _ := sema.callees_of(body.session, body.file, node)
		if len(candidates) == 0 {
			return false
		}
		symbol := sema.procedure_symbol(body.session, candidates[0].symbol)
		return symbol != nil && is_making(body.analysis, symbol)
	}
	type := type_of(body, value)
	return type != nil && !sema.carries_memory(body.session, type)
}
