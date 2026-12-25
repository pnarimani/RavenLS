package coroutines

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:os"

@(private)
Reader :: struct {
	analysis:  ^Analysis,
	session:   ^sema.Session,
	file:      ^syntax.File,
	body:      ^Body,
	steps:     [dynamic]Step,
	targets:   [dynamic]Target,
	borrowed:  map[int]bool,
}

@(private)
Target :: struct {
	label:   string,
	loop:    ^Loop,
	is_open: bool,
	is_left: bool,
}

@(private)
directory_of :: proc(path: string) -> string {
	return os.dir(path)
}

@(private)
read_body :: proc(analysis: ^Analysis, file: ^syntax.File, literal: ^ast.Proc_Lit, procedure: Procedure) -> ^Body {
	body := new(Body)
	body.procedure = procedure
	body.calls = make([dynamic]^Call)
	body.loops = make([dynamic]^Loop)
	body.reads = make(map[int]int)
	reader := Reader {
		analysis = analysis,
		session  = analysis.session,
		file     = file,
		body     = body,
		steps    = make([dynamic]Step),
		targets  = make([dynamic]Target),
		borrowed = make(map[int]bool),
	}
	parameters := make([dynamic]int)
	if literal.type != nil && literal.type.params != nil {
		for field in literal.type.params.list {
			for name in field.names {
				append(&parameters, name_of_parameter(name).pos.offset)
			}
		}
	}
	body.parameters = parameters[:]
	statement := literal.body
	if bodies := sema.bodies_in(analysis.session, file); bodies.find != nil {
		statement = bodies.find(bodies.data, file, literal)
	}
	if statement != nil {
		read_statement(&reader, statement)
	}
	body.steps = reader.steps[:]
	return body
}

@(private = "file")
name_of_parameter :: proc(name: ^ast.Expr) -> ^ast.Node {
	if poly, is_poly := name.derived.(^ast.Poly_Type); is_poly && poly.type != nil {
		return poly.type
	}
	return name
}

@(private)
begin_steps :: proc(r: ^Reader) -> (outer: [dynamic]Step) {
	outer = r.steps
	r.steps = make([dynamic]Step)
	return
}

@(private)
end_steps :: proc(r: ^Reader, outer: [dynamic]Step) -> (steps: []Step) {
	steps = r.steps[:]
	r.steps = outer
	return
}

@(private)
steps_of :: proc(r: ^Reader, statements: ..^ast.Stmt) -> []Step {
	outer := begin_steps(r)
	for statement in statements {
		read_statement(r, statement)
	}
	return end_steps(r, outer)
}

@(private = "file")
label_of :: proc(label: ^ast.Expr) -> string {
	if label == nil {
		return ""
	}
	ident, is_ident := label.derived.(^ast.Ident)
	return ident.name if is_ident else ""
}

@(private)
leave :: proc(r: ^Reader, kind: Leave_Kind, label := "") {
	append(&r.steps, Leave{kind, label})
	switch kind {
	case .Return, .Never:
		for &target in r.targets {
			target.is_left = true
		}
	case .Break, .Continue:
		#reverse for &target in r.targets {
			is_wanted := target.label == label if label != "" else target.loop != nil || kind == .Break && !target.is_open
			if !is_wanted {
				target.is_left = true
				continue
			}
			target.is_left ||= kind == .Break
			break
		}
	case .Fallthrough:
	}
}

@(private)
read_statement :: proc(r: ^Reader, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Expr_Stmt:
		first := len(r.body.calls)
		read(r, node.expr)
		if call := call_of(r, node.expr, first); call != nil {
			call.handle = .Dropped
		}
	case ^ast.Tag_Stmt:
		read_statement(r, node.stmt)
	case ^ast.Assign_Stmt:
		read_assignment(r, node)
	case ^ast.Value_Decl:
		read_declaration(r, node)
	case ^ast.Block_Stmt:
		read_block(r, node)
	case ^ast.If_Stmt:
		outer := begin_steps(r)
		append(&r.targets, Target{label = label_of(node.label), is_open = true})
		read_statement(r, node.init)
		read(r, node.cond)
		branch := new(Branch)
		branch.alternatives = make([][]Step, 2)
		branch.alternatives[0] = steps_of(r, node.body)
		branch.alternatives[1] = steps_of(r, node.else_stmt)
		branch.is_complete = true
		append(&r.steps, branch)
		pop(&r.targets)
		append_block(r, end_steps(r, outer), label_of(node.label))
	case ^ast.When_Stmt:
		read_when(r, node)
	case ^ast.For_Stmt:
		read_for(r, node)
	case ^ast.Range_Stmt:
		read_range(r, node, node.label, node.init, node.vals, node.expr, node.body)
	case ^ast.Unroll_Range_Stmt:
		values := make([]^ast.Expr, 2)
		values[0], values[1] = node.val0, node.val1
		read_range(r, node, node.label, nil, values, node.expr, node.body)
	case ^ast.Switch_Stmt:
		outer := begin_steps(r)
		read_statement(r, node.init)
		read(r, node.cond)
		read_clauses(r, node.body, label_of(node.label), !node.partial && node.cond != nil && is_enumeration(r, node.cond))
		append_block(r, end_steps(r, outer))
	case ^ast.Type_Switch_Stmt:
		outer := begin_steps(r)
		if node.tag != nil {
			if tag, is_tag := node.tag.derived.(^ast.Assign_Stmt); is_tag {
				for value in tag.rhs {
					read(r, value)
				}
			}
		}
		read_clauses(r, node.body, label_of(node.label), false)
		append_block(r, end_steps(r, outer))
	case ^ast.Return_Stmt:
		for result in node.results {
			read(r, result)
		}
		leave(r, .Return)
	case ^ast.Branch_Stmt:
		label := node.label.name if node.label != nil else ""
		#partial switch node.tok.kind {
		case .Break:
			leave(r, .Break, label)
		case .Continue:
			leave(r, .Continue, label)
		case .Fallthrough:
			leave(r, .Fallthrough)
		}
	case ^ast.Defer_Stmt:
		deferred := new(Deferred)
		deferred.start, deferred.end = syntax.extent_of(node)
		deferred.steps = steps_of(r, node.stmt)
		append(&r.steps, deferred)
	case ^ast.Using_Stmt:
		for expression in node.list {
			read(r, expression)
		}
	}
}

@(private = "file")
append_block :: proc(r: ^Reader, steps: []Step, label := "") {
	block := new(Block)
	block^ = {steps, label}
	append(&r.steps, block)
}

@(private = "file")
read_block :: proc(r: ^Reader, node: ^ast.Block_Stmt) {
	label := label_of(node.label)
	append(&r.targets, Target{label = label, is_open = true})
	steps := steps_of(r, ..node.stmts)
	pop(&r.targets)
	append_block(r, steps, label)
}

@(private = "file")
read_when :: proc(r: ^Reader, node: ^ast.When_Stmt) {
	taken := node.body
	if node.cond != nil {
		operand, _ := sema.operand_of_expression(r.session, r.file, node.cond)
		if value, is_known := operand.value.(bool); is_known && !value {
			taken = node.else_stmt
		}
	}
	if taken == nil {
		return
	}
	block, is_block := taken.derived.(^ast.Block_Stmt)
	if !is_block {
		read_statement(r, taken)
		return
	}
	for statement in block.stmts {
		read_statement(r, statement)
	}
}

@(private = "file")
is_enumeration :: proc(r: ^Reader, expression: ^ast.Expr) -> bool {
	type := sema.base_type(sema.type_of_expression(r.session, r.file, expression))
	if type == nil {
		return false
	}
	_, is_enum := type.variant.(sema.Enum)
	return is_enum
}

@(private = "file")
read_clauses :: proc(r: ^Reader, body: ^ast.Stmt, label: string, is_covered: bool) {
	if body == nil {
		return
	}
	block, is_block := body.derived.(^ast.Block_Stmt)
	if !is_block {
		return
	}
	branch := new(Branch)
	branch.is_switch = true
	branch.is_complete = is_covered
	branch.label = label
	alternatives := make([dynamic][]Step)
	append(&r.targets, Target{label = label})
	for statement in block.stmts {
		clause := statement.derived.(^ast.Case_Clause) or_continue
		outer := begin_steps(r)
		for expression in clause.list {
			read(r, expression)
		}
		for inner in clause.body {
			read_statement(r, inner)
		}
		append(&alternatives, end_steps(r, outer))
		branch.is_complete ||= len(clause.list) == 0
	}
	pop(&r.targets)
	branch.alternatives = alternatives[:]
	append(&r.steps, branch)
}

@(private = "file")
begin_loop :: proc(r: ^Reader, node: ^ast.Node, label: string) -> ^Loop {
	loop := new(Loop)
	loop.start = node.pos.offset
	loop.label = label
	loop.first_call = len(r.body.calls)
	append(&r.targets, Target{label = label, loop = loop})
	return loop
}

@(private = "file")
end_loop :: proc(r: ^Reader, loop: ^Loop) {
	target := pop(&r.targets)
	loop.last_call = len(r.body.calls)
	loop.is_endless = !loop.can_end && !target.is_left
	if loop.is_endless {
		for &outer in r.targets {
			if outer.loop != nil {
				outer.loop.has_endless = true
			}
		}
	}
	append(&r.body.loops, loop)
	append(&r.steps, loop)
}

@(private = "file")
read_for :: proc(r: ^Reader, node: ^ast.For_Stmt) {
	outer := begin_steps(r)
	read_statement(r, node.init)
	loop := begin_loop(r, node, label_of(node.label))
	loop.start = node.for_pos.offset
	loop.end = loop.start + len("for")
	head := begin_steps(r)
	if node.cond != nil {
		read(r, node.cond)
		operand, _ := sema.operand_of_expression(r.session, r.file, node.cond)
		value, is_constant := operand.value.(bool)
		loop.can_end = !is_constant || !value
	}
	loop.head = end_steps(r, head)
	loop.body = steps_of(r, node.body)
	loop.post = steps_of(r, node.post)
	end_loop(r, loop)
	append_block(r, end_steps(r, outer))
}

@(private = "file")
read_range :: proc(r: ^Reader, node: ^ast.Node, label: ^ast.Expr, init: ^ast.Stmt, values: []^ast.Expr, expression: ^ast.Expr, body: ^ast.Stmt) {
	if expression == nil {
		return
	}
	outer := begin_steps(r)
	read_statement(r, init)
	origin := read(r, expression)
	start, end := syntax.extent_of(expression)
	is_named := origin.kind == .Variable
	if !is_named && origin.kind != .Other && sema.carries_memory(r.session, sema.type_of_expression(r.session, r.file, expression)) {
		append(&r.steps, Set{start, origin})
		origin = {kind = .Variable, variable = start}
	}
	loop := begin_loop(r, node, label_of(label))
	loop.can_end = true
	head := begin_steps(r)
	if origin.kind == .Variable {
		append(&r.steps, Use{origin.variable, syntax.source_of(r.file, expression) if is_named else "", start, end})
	}
	for value in values {
		if value == nil {
			continue
		}
		if taken, is_taken := value.derived.(^ast.Unary_Expr); is_taken {
			if taken.expr != nil {
				r.borrowed[taken.expr.pos.offset] = true
			}
			continue
		}
		append(&r.steps, Set{variable = value.pos.offset})
	}
	loop.head = end_steps(r, head)
	loop.body = steps_of(r, body)
	end_loop(r, loop)
	append_block(r, end_steps(r, outer))
}

@(private = "file")
call_of :: proc(r: ^Reader, expression: ^ast.Expr, first: int) -> ^Call {
	if expression == nil {
		return nil
	}
	start, end := syntax.extent_of(ast.unparen_expr(expression))
	for call in r.body.calls[first:] {
		if call.start == start && call.end == end {
			return call
		}
	}
	return nil
}

@(private = "file")
keep_handle :: proc(r: ^Reader, call: ^Call, target: ^ast.Expr) {
	if call == nil {
		return
	}
	ident, is_ident := target.derived.(^ast.Ident)
	if !is_ident {
		return
	}
	if ident.name == "_" {
		call.handle = .Dropped
	} else if variable, is_local := local_variable(r, ident); is_local {
		call.handle = .In_Variable
		call.variable = variable
	}
}

@(private = "file")
set_variable :: proc(r: ^Reader, ident: ^ast.Ident, variable: int, origin: Origin) {
	is_memory := sema.carries_memory(r.session, sema.type_of_expression(r.session, r.file, ident))
	is_allocator := origin.kind == .Temporary_Allocator || origin.kind == .Coroutine_Allocator || origin.kind == .Variable
	append(&r.steps, Set{variable, origin if is_memory || is_allocator else {}})
}

@(private = "file")
read_declaration :: proc(r: ^Reader, node: ^ast.Value_Decl) {
	if !node.is_mutable {
		return
	}
	origins := make([]Origin, len(node.values))
	calls := make([]^Call, len(node.values))
	for value, i in node.values {
		first := len(r.body.calls)
		origins[i] = read(r, value)
		calls[i] = call_of(r, value, first)
	}
	for name, i in node.names {
		ident := name.derived.(^ast.Ident) or_continue
		at := i if len(node.values) == len(node.names) else 0
		if at < len(calls) {
			keep_handle(r, calls[at], name)
		}
		if variable, is_local := local_variable(r, ident); is_local {
			set_variable(r, ident, variable, origins[at] if at < len(origins) else {})
		}
	}
}

@(private = "file")
read_assignment :: proc(r: ^Reader, node: ^ast.Assign_Stmt) {
	origins := make([]Origin, len(node.rhs))
	calls := make([]^Call, len(node.rhs))
	for value, i in node.rhs {
		first := len(r.body.calls)
		origins[i] = read(r, value)
		calls[i] = call_of(r, value, first)
	}
	for target, i in node.lhs {
		note_context(r, target)
		at := i if len(node.rhs) == len(node.lhs) else 0
		if node.op.kind != .Eq || at >= len(node.rhs) {
			read(r, target)
			continue
		}
		keep_handle(r, calls[at], target)
		if ident, is_ident := target.derived.(^ast.Ident); is_ident {
			if ident.name == "_" {
				continue
			}
			if variable, is_local := local_variable(r, ident); is_local {
				set_variable(r, ident, variable, origins[at])
				continue
			}
		} else {
			read(r, target)
		}
		storage := sema.storage_of(r.session, r.file, target)
		if storage.holder == nil || storage.name == nil || !sema.carries_memory(r.session, sema.type_of_expression(r.session, r.file, target)) {
			continue
		}
		if sema.is_shared_variable(storage.holder) || storage.holder.kind == .Parameter && (storage.is_through || storage.is_entry) {
			start, end := syntax.extent_of(node.rhs[at])
			append(&r.steps, Escape{storage.name.name, origins[at], start, end})
		}
	}
}

@(private = "file")
note_context :: proc(r: ^Reader, target: ^ast.Expr) {
	#partial switch node in target.derived {
	case ^ast.Implicit:
		if node.tok.kind == .Context {
			r.body.sets_allocator = true
			r.body.sets_temporary = true
		}
	case ^ast.Selector_Expr:
		if !is_context(node.expr) || node.field == nil {
			return
		}
		switch node.field.name {
		case "allocator":
			r.body.sets_allocator = true
		case "temp_allocator":
			r.body.sets_temporary = true
		}
	}
}
