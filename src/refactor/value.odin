package refactor

import "../sema"
import "../syntax"
import "base:runtime"
import "core:odin/ast"
import "core:strings"
import "core:odin/tokenizer"
import "core:reflect"
import "core:slice"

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
		if is_range_operator(value.op.kind) {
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
	if _, is_method := path[at - 1].derived.(^ast.Selector_Call_Expr); is_method {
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

use_of_value :: proc(found: ^Scan, path: []^ast.Node) -> Reason {
	at := len(path) - 1
	for at > 0 {
		if _, is_paren := path[at - 1].derived.(^ast.Paren_Expr); !is_paren {
			break
		}
		at -= 1
	}
	node := path[at]
	if at == 0 {
		return nil
	}
	#partial switch parent in path[at - 1].derived {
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
	case ^ast.Return_Stmt:
		if len(parent.results) == 1 && result_count(path) > 1 {
			return "the return takes several values of the expression"
		}
	}
	return place_use(found, path)
}

@(private = "file")
result_count :: proc(path: []^ast.Node) -> (count: int) {
	#reverse for node in path {
		literal := node.derived.(^ast.Proc_Lit) or_continue
		if literal.type == nil || literal.type.results == nil {
			return
		}
		for field in literal.type.results.list {
			count += max(len(field.names), 1)
		}
		return
	}
	return
}

@(private = "file")
place_use :: proc(found: ^Scan, path: []^ast.Node) -> Reason {
	at := len(path) - 1
	value := ast.unparen_expr(cast(^ast.Expr)path[at])
	for at > 0 && sema.holding_of(found.session, found.file, path[at - 1], path[at]) != .Elsewhere {
		at -= 1
	}
	if at == 0 {
		return nil
	}
	top := path[at]
	#partial switch parent in path[at - 1].derived {
	case ^ast.Assign_Stmt:
		for target in parent.lhs {
			if target == top {
				return "it is assigned to"
			}
		}
		if at > 1 {
			if _, is_switch := path[at - 2].derived.(^ast.Type_Switch_Stmt); is_switch && is_by_reference(parent.lhs) {
				return "the switch refers to it"
			}
		}
	case ^ast.Unary_Expr:
		if parent.op.kind == .And {
			return "its address is taken"
		}
	case ^ast.Slice_Expr:
		if parent.expr == top && holds_parts(found, top) {
			return "it is sliced, which needs the array itself"
		}
	case ^ast.Range_Stmt:
		if parent.expr == top && (is_by_reference(parent.vals) || holds_parts(found, top) && is_stored(value)) {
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
holds_parts :: proc(found: ^Scan, node: ^ast.Node) -> bool {
	type := type_of_node(found, node)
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

context_dependence :: proc(found: ^Scan, node: ^ast.Expr) -> (default_name: string, is_dependent: bool) {
	return dependence(found.session, found.file, node)
}

dependence :: proc(session: ^sema.Session, file: ^syntax.File, node: ^ast.Expr) -> (default_name: string, is_dependent: bool) {
	if node == nil {
		return
	}
	#partial switch value in node.derived {
	case ^ast.Basic_Lit:
		#partial switch value.tok.kind {
		case .Integer:
			return "int", true
		case .Float:
			if is_integer_in_exponent_form(value.tok.text) {
				return "int", true
			}
			return "f64", true
		case .String:
			return "string", true
		case .Rune:
			return "rune", true
		case .Imag:
			return "complex128", true
		}
	case ^ast.Ident:
		return untyped_constant(session, file, value)
	case ^ast.Selector_Expr:
		return untyped_constant(session, file, value.field)
	case ^ast.Call_Expr:
		return built_in_constant(session, file, value)
	case ^ast.Implicit_Selector_Expr, ^ast.Auto_Cast:
		return "", true
	case ^ast.Comp_Lit:
		return "", value.type == nil
	case ^ast.Paren_Expr:
		return dependence(session, file, value.expr)
	case ^ast.Unary_Expr:
		if value.op.kind != .And {
			return dependence(session, file, value.expr)
		}
	case ^ast.Ternary_If_Expr:
		return either_dependent(session, file, value.x, value.y)
	case ^ast.Ternary_When_Expr:
		return either_dependent(session, file, value.x, value.y)
	case ^ast.Binary_Expr:
		#partial switch value.op.kind {
		case .Shl, .Shr:
			return dependence(session, file, value.left)
		case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq, .In, .Not_In:
			return "bool", true
		}
		return both_dependent(session, file, value.left, value.right)
	}
	return
}

@(private = "file")
is_integer_in_exponent_form :: proc(text: string) -> bool {
	return strings.index_byte(text, '.') < 0 && strings.index_any(text, "eE") >= 0 && !strings.contains(text, "e-") && !strings.contains(text, "E-")
}

@(private = "file")
either_dependent :: proc(session: ^sema.Session, file: ^syntax.File, left, right: ^ast.Expr) -> (default_name: string, is_dependent: bool) {
	for branch in ([]^ast.Expr{left, right}) {
		if ident, is_ident := ast.unparen_expr(branch).derived.(^ast.Ident); is_ident && ident.name == "nil" {
			return "", true
		}
	}
	return both_dependent(session, file, left, right)
}

@(private = "file")
built_in_constant :: proc(session: ^sema.Session, file: ^syntax.File, call: ^ast.Call_Expr) -> (default_name: string, is_dependent: bool) {
	if whole, ok := sema.operand_of_expression(session, file, call); !ok || whole.mode != .Constant {
		return
	}
	callee := ast.unparen_expr(call.expr)
	if directive, is_directive := callee.derived.(^ast.Basic_Directive); is_directive {
		if directive.name == "config" && len(call.args) == 2 {
			return dependence(session, file, call.args[1])
		}
		return
	}
	ident := callee.derived.(^ast.Ident) or_return
	operand := sema.operand_of_expression(session, file, ident) or_return
	builtin := operand.symbol
	if builtin == nil || builtin.kind != .Builtin {
		return
	}
	switch builtin.name {
	case "size_of", "align_of", "len", "cap":
		return "int", true
	case "min", "max", "abs", "clamp", "complex", "quaternion", "real", "imag", "jmag", "kmag", "conj":
	case:
		return
	}
	for argument in call.args {
		part := dependence(session, file, value_of_argument(argument)) or_return
		if default_name == "" || rank_of(part) > rank_of(default_name) {
			default_name = part
		}
	}
	switch builtin.name {
	case "complex":
		return "complex128", true
	case "quaternion":
		return "quaternion256", true
	case "real", "imag", "jmag", "kmag":
		return "f64", true
	}
	return default_name, default_name != ""
}

rank_of :: proc(default_name: string) -> int {
	switch default_name {
	case "int":
		return 1
	case "rune":
		return 2
	case "f64":
		return 3
	case "complex128":
		return 4
	case "quaternion256":
		return 5
	}
	return 0
}

@(private = "file")
both_dependent :: proc(session: ^sema.Session, file: ^syntax.File, left, right: ^ast.Expr) -> (default_name: string, is_dependent: bool) {
	first := dependence(session, file, left) or_return
	second := dependence(session, file, right) or_return
	if first == "" || second == "" {
		return "", true
	}
	if rank_of(second) > rank_of(first) {
		return second, true
	}
	return first, true
}

@(private = "file")
untyped_constant :: proc(session: ^sema.Session, file: ^syntax.File, ident: ^ast.Ident) -> (default_name: string, is_dependent: bool) {
	operand := sema.operand_of_expression(session, file, ident) or_return
	if operand.symbol == nil || operand.symbol.kind != .Constant {
		return
	}
	type := sema.type_of(session, operand.symbol)
	if type == nil {
		return
	}
	basic := sema.default_type(type)
	if basic == type {
		return
	}
	return sema.text_of_type(session, basic), true
}

is_open_type :: proc(type: ^sema.Type) -> bool {
	#partial switch variant in type.variant {
	case sema.Generic:
		return true
	case sema.Basic:
		return variant.name == "any" || sema.default_type(type) != type
	}
	return false
}

@(private = "file")
Equal_Search :: struct {
	found:   ^Scan,
	value:   ^ast.Expr,
	kind:    typeid,
	code:    string,
	names:   []Name,
	type:    string,
	stack:   [dynamic]^ast.Node,
	matches: [dynamic][]^ast.Node,
}

equal_values :: proc(found: ^Scan, value: ^ast.Expr) -> [][]^ast.Node {
	start, end := value.pos.offset, value.end.offset
	search := Equal_Search {
		found   = found,
		value   = value,
		kind    = reflect.union_variant_typeid(value.derived),
		code    = found.file.text[start:end],
		names   = names_within(found, start, end),
		type    = type_at_place(found, path_to(found, value)),
		stack   = make([dynamic]^ast.Node),
		matches = make([dynamic][]^ast.Node),
	}
	visitor := ast.Visitor{visit_equal, &search}
	syntax.walk_with_bodies(&visitor, found.file, found.declaration, sema.bodies_in(found.session, found.file))
	return search.matches[:]
}

@(private = "file")
path_to :: proc(found: ^Scan, value: ^ast.Expr) -> []^ast.Node {
	path := sema.path_in(found.session, found.file, value.pos.offset)
	#reverse for node, i in path {
		if node == cast(^ast.Node)value {
			return path[:i + 1]
		}
	}
	return path
}

@(private = "file")
type_at_place :: proc(found: ^Scan, path: []^ast.Node) -> string {
	type, written_as, reason := written_type(found, path)
	switch {
	case reason != nil:
		return ""
	case written_as != "":
		return written_as
	case type != nil:
		return sema.text_of_type(found.session, type)
	}
	value := ast.unparen_expr(cast(^ast.Expr)path[len(path) - 1])
	if default_name, is_dependent := context_dependence(found, value); is_dependent && default_name != "" {
		return default_name if takes_default(found, path) else ""
	}
	return sema.text_of_type(found.session, type_of_node(found, value))
}

@(private = "file")
takes_default :: proc(found: ^Scan, path: []^ast.Node) -> bool {
	site := Site{found.session, found.file, path, {}}
	if sema.holds_its_parts(place_at(site, len(path) - 1).type) {
		return false
	}
	for i := len(path) - 1; i > 0; i -= 1 {
		#partial switch parent in path[i - 1].derived {
		case ^ast.Paren_Expr, ^ast.Unary_Expr:
		case ^ast.Binary_Expr:
			other := parent.right if parent.left == path[i] else parent.left
			if _, is_dependent := context_dependence(found, other); !is_dependent {
				return is_shift_amount(path) || !is_unknown(type_of_node(found, other))
			}
		case:
			return true
		}
	}
	return true
}

@(private = "file")
is_unknown :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return true
	}
	_, is_generic := base.variant.(sema.Generic)
	return is_generic
}

@(private = "file")
visit_equal :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	search := (^Equal_Search)(visitor.data)
	if node == nil {
		pop(&search.stack)
		return nil
	}
	append(&search.stack, node)
	if reflect.union_variant_typeid(node.derived) == search.kind && is_equal(search, cast(^ast.Expr)node) {
		path := make([dynamic]^ast.Node, 0, len(search.stack))
		append(&path, ..search.stack[:])
		for len(path) > 1 {
			if _, is_paren := path[len(path) - 2].derived.(^ast.Paren_Expr); !is_paren {
				break
			}
			pop(&path)
		}
		if is_value_place(path[:]) && use_of_value(search.found, path[:]) == nil && type_at_place(search.found, path[:]) == search.type {
			append(&search.matches, path[:])
			pop(&search.stack)
			return nil
		}
	}
	return visitor
}

@(private = "file")
is_equal :: proc(search: ^Equal_Search, node: ^ast.Expr) -> bool {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	found := search.found
	start, end := node.pos.offset, node.end.offset
	if !is_same_code(search.code, found.file.text[start:end]) {
		return false
	}
	names := names_within(found, start, end)
	if len(names) != len(search.names) {
		return false
	}
	for &name, i in names {
		other := &search.names[i]
		if name.has_target != other.has_target || name.target != other.target {
			return false
		}
		if !is_typed_alike(found, &name, other) {
			return false
		}
	}
	return true
}

@(private = "file")
is_typed_alike :: proc(found: ^Scan, first, second: ^Name) -> bool {
	if len(first.path) == 0 || len(second.path) == 0 {
		return len(first.path) == len(second.path)
	}
	a := type_of_node(found, first.path[len(first.path) - 1])
	b := type_of_node(found, second.path[len(second.path) - 1])
	return a == b || sema.text_of_type(found.session, a, context.temp_allocator) == sema.text_of_type(found.session, b, context.temp_allocator)
}

@(private = "file")
is_same_code :: proc(first, second: string) -> bool {
	if first == second {
		return true
	}
	a, b: tokenizer.Tokenizer
	ignore :: proc(position: tokenizer.Pos, message: string, arguments: ..any) {}
	tokenizer.init(&a, first, "", ignore)
	tokenizer.init(&b, second, "", ignore)
	for {
		left, right := next_token(&a), next_token(&b)
		if left.kind != right.kind || left.text != right.text {
			return false
		}
		if left.kind == .EOF {
			return true
		}
	}
}

@(private = "file")
next_token :: proc(scanner: ^tokenizer.Tokenizer) -> tokenizer.Token {
	skipped := []tokenizer.Token_Kind{.Comment, .Semicolon}
	for {
		token := tokenizer.scan(scanner)
		if !slice.contains(skipped, token.kind) {
			return token
		}
	}
}
