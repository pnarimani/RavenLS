package switch_cases

import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

@(private = "file")
DIRECTIVE :: "#partial"

@(private)
Target :: struct {
	session:    ^sema.Session,
	file:       ^syntax.File,
	body:       ^ast.Block_Stmt,
	clauses:    []^ast.Case_Clause,
	label:      ^ast.Expr,
	switch_at:  int,
	is_partial: bool,
	members:    []^sema.Symbol,
	variants:   []^sema.Type,
}

@(private)
switch_to_complete :: proc(session: ^sema.Session, file: ^syntax.File, offset: int) -> (target: Target, ok: bool) {
	path := syntax.path_at(file, past_directive(file.text, offset))
	at := innermost_switch(path)
	if at < 0 || is_in_a_case_body(path[at + 1:]) || !syntax.are_blocks_closed(file, path[:at]) {
		return
	}
	target.session = session
	target.file = file
	body: ^ast.Stmt
	#partial switch node in path[at].derived {
	case ^ast.Switch_Stmt:
		body, target.label, target.switch_at, target.is_partial = node.body, node.label, node.switch_pos.offset, node.partial
	case ^ast.Type_Switch_Stmt:
		body, target.label, target.switch_at, target.is_partial = node.body, node.label, node.switch_pos.offset, node.partial
	}
	target.body = body.derived.(^ast.Block_Stmt) or_return
	if !is_whole(file, path[at], target.body) {
		return
	}
	clauses := make([dynamic]^ast.Case_Clause)
	for statement in target.body.stmts {
		append(&clauses, statement.derived.(^ast.Case_Clause) or_return)
	}
	target.clauses = clauses[:]
	#partial switch node in path[at].derived {
	case ^ast.Switch_Stmt:
		target.members = missing_members(&target, node) or_return
	case ^ast.Type_Switch_Stmt:
		target.variants = missing_variants(&target, node) or_return
	}
	return target, len(target.members) + len(target.variants) > 0
}

@(private = "file")
past_directive :: proc(code: string, offset: int) -> int {
	for start := max(offset - len(DIRECTIVE) + 1, 0); start <= offset && start < len(code); start += 1 {
		if !strings.has_prefix(code[start:], DIRECTIVE) {
			continue
		}
		end := start + len(DIRECTIVE)
		for end < len(code) && (code[end] == ' ' || code[end] == '\t') {
			end += 1
		}
		return end
	}
	return offset
}

@(private = "file")
innermost_switch :: proc(path: []^ast.Node) -> int {
	#reverse for node, i in path {
		#partial switch _ in node.derived {
		case ^ast.Switch_Stmt, ^ast.Type_Switch_Stmt:
			return i
		}
	}
	return -1
}

@(private = "file")
is_in_a_case_body :: proc(inside: []^ast.Node) -> bool {
	for node, i in inside {
		clause, is_clause := node.derived.(^ast.Case_Clause)
		if !is_clause || i + 1 >= len(inside) {
			continue
		}
		for statement in clause.body {
			if cast(^ast.Node)statement == inside[i + 1] {
				return true
			}
		}
	}
	return false
}

@(private = "file")
is_whole :: proc(file: ^syntax.File, statement: ^ast.Node, body: ^ast.Block_Stmt) -> bool {
	start, end := syntax.first_offset(statement), body.close.offset
	if end <= body.open.offset || !syntax.is_closing_brace(file, end) {
		return false
	}
	for error in syntax.errors(file) {
		if start <= error.offset && error.offset <= end {
			return false
		}
	}
	return true
}

@(private = "file")
missing_members :: proc(target: ^Target, statement: ^ast.Switch_Stmt) -> (missing: []^sema.Symbol, ok: bool) {
	if statement.cond == nil {
		return
	}
	subject := sema.operand_between(target.session, target.file, statement.cond.pos.offset, statement.cond.end.offset) or_return
	base := sema.base_type(subject.type)
	if subject.mode == .Type || base == nil {
		return
	}
	enumeration := base.variant.(sema.Enum) or_return
	worths := make([]i128, len(enumeration.values))
	for value, i in enumeration.values {
		sema.type_of(target.session, value)
		worths[i] = value.value.(i128) or_return
	}
	covered := make(map[i128]bool)
	for clause in target.clauses {
		for expression in clause.list {
			low, high := bounds_of(target, expression, subject.type) or_return
			for worth in worths {
				if low <= worth && worth <= high {
					covered[worth] = true
				}
			}
		}
	}
	found := make([dynamic]^sema.Symbol)
	for value, i in enumeration.values {
		if value.name != "_" && worths[i] not_in covered {
			covered[worths[i]] = true
			append(&found, value)
		}
	}
	return found[:], true
}

@(private = "file")
bounds_of :: proc(target: ^Target, expression: ^ast.Expr, type: ^sema.Type) -> (low, high: i128, ok: bool) {
	if range, is_binary := expression.derived.(^ast.Binary_Expr); is_binary {
		#partial switch range.op.kind {
		case .Range_Half, .Range_Full, .Ellipsis:
			low = worth_of(target, range.left, type) or_return
			high = worth_of(target, range.right, type) or_return
			return low, high - 1 if range.op.kind == .Range_Half else high, true
		}
	}
	low = worth_of(target, expression, type) or_return
	return low, low, true
}

@(private = "file")
worth_of :: proc(target: ^Target, expression: ^ast.Expr, type: ^sema.Type) -> (worth: i128, ok: bool) {
	operand := sema.operand_between(target.session, target.file, expression.pos.offset, expression.end.offset) or_return
	if operand.mode != .Constant || !sema.is_same_type(target.session, operand.type, type) {
		return
	}
	return operand.value.(i128)
}

@(private = "file")
missing_variants :: proc(target: ^Target, statement: ^ast.Type_Switch_Stmt) -> (missing: []^sema.Type, ok: bool) {
	tag := statement.tag.derived.(^ast.Assign_Stmt) or_return
	if len(tag.rhs) == 0 {
		return
	}
	subject := sema.operand_between(target.session, target.file, tag.rhs[0].pos.offset, tag.rhs[0].end.offset) or_return
	type := subject.type
	if base := sema.base_type(type); base != nil {
		if pointer, is_pointer := base.variant.(sema.Pointer); is_pointer {
			type = pointer.element
		}
	}
	variants := sema.variants_in(target.session, type)
	for variant in variants {
		if !sema.is_known(variant) {
			return
		}
	}
	handled := make([]bool, len(variants))
	for clause in target.clauses {
		for expression in clause.list {
			if ident, is_ident := expression.derived.(^ast.Ident); is_ident && ident.name == "nil" {
				continue
			}
			handled[variant_named(target, expression, variants) or_return] = true
		}
	}
	found := make([dynamic]^sema.Type)
	for variant, i in variants {
		if !handled[i] {
			append(&found, variant)
		}
	}
	return found[:], true
}

@(private = "file")
variant_named :: proc(target: ^Target, expression: ^ast.Expr, variants: []^sema.Type) -> (index: int, ok: bool) {
	operand := sema.operand_between(target.session, target.file, expression.pos.offset, expression.end.offset) or_return
	if operand.mode != .Type {
		return
	}
	for variant, i in variants {
		if sema.is_same_type(target.session, variant, operand.type) {
			return i, true
		}
	}
	return
}
