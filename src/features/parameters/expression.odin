package parameters

import "../../refactor"
import "../../sema"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Parameter_Use :: struct {
	index: int,
	path:  []^ast.Node,
}

@(private)
Extraction :: struct {
	search:      ^usages.Search,
	file:        ^syntax.File,
	session:     ^sema.Session,
	found:       ^refactor.Scan,
	procedure:   Procedure,
	declared_at: []^ast.Node,
	body:        ^ast.Block_Stmt,
	body_at:     int,
	path:        []^ast.Node,
	value:       ^ast.Expr,
	start, end:  int,
	uses:        []Parameter_Use,
	globals:     []sema.Target,
	effects:     refactor.Effects,
	is_constant: bool,
	type:        ^sema.Type,
	type_name:   string,
}

@(private)
analyze :: proc(search: ^usages.Search, file: ^syntax.File, start, end: int) -> (x: Extraction, reason: refactor.Reason, is_offered: bool) {
	selection := refactor.select(file, start, end)
	if selection.is_cursor || len(selection.path) == 0 || selection.expression < 0 {
		return
	}
	at := selection.expression
	x.search, x.file, x.path = search, file, selection.path[:at + 1]
	literal_at := -1
	#reverse for node, i in x.path[:at] {
		if _, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
			literal_at = i
			break
		}
	}
	if literal_at < 0 {
		return
	}
	literal := x.path[literal_at].derived.(^ast.Proc_Lit)
	if literal.body == nil || literal_at + 1 >= len(x.path) || x.path[literal_at + 1] != &literal.body.stmt_base {
		return
	}
	x.body = literal.body.derived.(^ast.Block_Stmt) or_return
	x.body_at = literal_at + 1
	node := cast(^ast.Expr)x.path[at]
	if !refactor.is_expression(node) || !refactor.is_value_place(x.path) {
		return
	}
	x.value = ast.unparen_expr(node)
	x.start, x.end = syntax.extent_of(node)
	session := usages.session_for(search, file)
	if kept := sema.kept_at(session, Analysis, file, start, end); kept != nil {
		x = kept.extraction
		x.search, x.session = search, session
		return x, kept.reason, kept.is_offered
	}
	x.session = session
	reason, is_offered = analyze_value(&x, literal_at)
	if !sema.is_cut_off(session) {
		sema.keep_at(session, new_clone(Analysis{x, reason, is_offered}), file, start, end)
	}
	return
}

@(private = "file")
Analysis :: struct {
	extraction: Extraction,
	reason:     refactor.Reason,
	is_offered: bool,
}

@(private = "file")
analyze_value :: proc(x: ^Extraction, literal_at: int) -> (reason: refactor.Reason, is_offered: bool) {
	file := x.file
	operand := sema.operand_between(x.session, file, x.value.pos.offset, x.value.end.offset) or_return
	#partial switch operand.mode {
	case .Invalid, .Type, .Builtin, .Group, .Import, .Label, .No_Value:
		return
	}
	count := sema.value_count_between(x.session, file, x.value.pos.offset, x.value.end.offset)
	if count == 0 {
		return
	}
	procedure, declared_at, is_named := procedure_at(x.path, literal_at)
	if !is_named {
		return "the procedure around it has no name", true
	}
	x.procedure = procedure
	x.declared_at = x.path[:declared_at + 1]
	if is_parameter_name(x.procedure, x.value) {
		return
	}
	is_offered = true
	if count > 1 {
		return "the expression has several values", true
	}
	if problem := declaration_problem(x.procedure, x.declared_at); problem != nil {
		return problem, true
	}
	x.found = refactor.scan(x.session, file, x.value.pos.offset) or_return
	if reason = refactor.use_of_value(x.found, x.path); reason != nil {
		return
	}
	x.effects = refactor.effects_of(x.found, x.value)
	x.is_constant = operand.mode == .Constant
	if reason = names_problem(x); reason != nil {
		return
	}
	if reason = place_problem(x, x.path); reason != nil {
		return
	}
	if reason = evaluation_problem(x, x.path); reason != nil {
		return
	}
	x.type, x.type_name, reason = type_of_value(x)
	return
}

@(private = "file")
is_parameter_name :: proc(procedure: Procedure, value: ^ast.Expr) -> bool {
	ident, is_ident := value.derived.(^ast.Ident)
	if !is_ident {
		return false
	}
	for parameter in procedure.parameters {
		if parameter.name == ident.name {
			return true
		}
	}
	return false
}

@(private = "file")
names_problem :: proc(x: ^Extraction) -> refactor.Reason {
	uses := make([dynamic]Parameter_Use)
	globals := make([dynamic]sema.Target)
	for &name in refactor.names_within(x.found, x.value.pos.offset, x.value.end.offset) {
		text := x.file.text[name.start:name.end]
		if refactor.is_member(&name) {
			continue
		}
		if name.written == nil {
			return fmt.aprintf("it is unknown what '%s' is", text)
		}
		if !name.has_target || name.target.offset >= x.value.pos.offset && name.target.offset < x.value.end.offset && name.target.path == x.file.path {
			continue
		}
		if name.written.kind == .Field {
			return fmt.aprintf("'%s' is brought by 'using'", text)
		}
		if name.target.path == x.file.path && name.target.offset == x.procedure.name.pos.offset {
			continue
		}
		if !name.is_local {
			if name.written.kind != .Import {
				append(&globals, name.target)
			}
			continue
		}
		index := parameter_index(x, name.target)
		if index < 0 {
			if is_in_signature(x, name.target) {
				return fmt.aprintf("only the procedure knows '%s'", text)
			}
			return fmt.aprintf("it uses the local '%s'", text)
		}
		parameter := x.procedure.parameters[index]
		if parameter.is_variadic {
			return fmt.aprintf("'%s' is variadic", parameter.name)
		}
		if _, is_poly := parameter.ident.derived.(^ast.Poly_Type); is_poly && name.written.kind != .Type {
			return fmt.aprintf("'%s' is a constant of the procedure", parameter.name)
		}
		append(&uses, Parameter_Use{index, path_to(x.value, name.start)})
	}
	x.uses = uses[:]
	x.globals = globals[:]
	return nil
}

@(private = "file")
parameter_index :: proc(x: ^Extraction, target: sema.Target) -> int {
	if target.path != x.file.path {
		return -1
	}
	for parameter, i in x.procedure.parameters {
		if parameter.ident == nil {
			continue
		}
		if ident := identifier_of(parameter.ident); ident != nil && ident.pos.offset == target.offset {
			return i
		}
	}
	return -1
}

@(private = "file")
is_in_signature :: proc(x: ^Extraction, target: sema.Target) -> bool {
	return target.path == x.file.path && target.offset >= x.procedure.literal.type.pos.offset && target.offset < x.body.pos.offset
}

@(private = "file")
path_to :: proc(root: ^ast.Expr, offset: int) -> []^ast.Node {
	Walk :: struct {
		offset: int,
		stack:  [dynamic]^ast.Node,
		found:  []^ast.Node,
	}
	walk := Walk{offset = offset, stack = make([dynamic]^ast.Node)}
	visitor := ast.Visitor {
		data = &walk,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			walk := (^Walk)(visitor.data)
			if node == nil {
				pop(&walk.stack)
				return nil
			}
			append(&walk.stack, node)
			if ident, is_ident := node.derived.(^ast.Ident); is_ident && ident.pos.offset == walk.offset && walk.found == nil {
				walk.found = slice.clone(walk.stack[:])
			}
			return visitor
		},
	}
	ast.walk(&visitor, root)
	return walk.found
}

@(private)
place_problem :: proc(x: ^Extraction, path: []^ast.Node) -> refactor.Reason {
	CONSTANT :: "only a constant can be used here"
	if callee, is_received := refactor.receives_code(x.session, x.file, path); is_received {
		return received_reason(callee)
	}
	for i := len(path) - 1; i > x.body_at; i -= 1 {
		node := path[i]
		#partial switch parent in path[i - 1].derived {
		case ^ast.Value_Decl:
			if !parent.is_mutable || is_static(parent) {
				return CONSTANT
			}
		case ^ast.When_Stmt:
			if parent.cond == node {
				return CONSTANT
			}
		case ^ast.Ternary_When_Expr:
			if parent.cond == node {
				return CONSTANT
			}
		case ^ast.Case_Clause:
			if slice.contains(parent.list, cast(^ast.Expr)node) {
				return "the cases of a switch are checked when compiling"
			}
		case ^ast.Field_Value:
			if parent.field == node {
				return CONSTANT
			}
		case ^ast.Index_Expr:
			if parent.index == node && refactor.is_constant(x.found, parent.expr) {
				return "a constant can only be indexed with a constant"
			}
		case ^ast.Binary_Expr:
			if parent.op.kind == .Add && x.is_constant && is_text(x, cast(^ast.Expr)node) {
				return "only constant strings can be added"
			}
		case ^ast.Call_Expr:
			if is_measured(x, parent) {
				return "the value is not used here, only its type"
			}
			if takes_constants(x, parent) || is_passed_as_constant(x, parent, node) {
				return CONSTANT
			}
		case ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Matrix_Type, ^ast.Bit_Set_Type, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Map_Type, ^ast.Proc_Type:
			return CONSTANT
		}
	}
	return nil
}

@(private)
received_reason :: proc(callee: string) -> string {
	return fmt.aprintf("'%s' receives the code of its arguments as text", callee)
}

@(private = "file")
is_static :: proc(declaration: ^ast.Value_Decl) -> bool {
	for attribute in declaration.attributes {
		for element in attribute.elems {
			key := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				key = pair.field
			}
			if ident := identifier_of(key); ident != nil && (ident.name == "static" || ident.name == "thread_local") {
				return true
			}
		}
	}
	return false
}

@(private = "file")
is_text :: proc(x: ^Extraction, node: ^ast.Expr) -> bool {
	default_name, _ := refactor.context_dependence(x.found, node)
	return default_name == "string"
}

@(private = "file")
is_measured :: proc(x: ^Extraction, call: ^ast.Call_Expr) -> bool {
	ident := identifier_of(call.expr)
	if ident == nil {
		return false
	}
	name := refactor.name_at(x.found, ident.pos.offset)
	if name == nil || name.written == nil || name.written.kind != .Builtin {
		return false
	}
	switch ident.name {
	case "size_of", "align_of", "offset_of", "type_of", "type_info_of", "typeid_of", "offset_of_member", "offset_of_selector":
		return true
	}
	return false
}

@(private = "file")
takes_constants :: proc(x: ^Extraction, call: ^ast.Call_Expr) -> bool {
	callee := ast.unparen_expr(call.expr)
	if ident := identifier_of(callee); ident != nil && ident.name == "swizzle" {
		return true
	}
	if selector, is_selector := callee.derived.(^ast.Selector_Expr); is_selector {
		ident := identifier_of(selector.expr)
		return ident != nil && ident.name == "intrinsics"
	}
	return false
}

@(private = "file")
is_passed_as_constant :: proc(x: ^Extraction, call: ^ast.Call_Expr, argument: ^ast.Node) -> bool {
	at, is_passed := slice.linear_search(call.args, cast(^ast.Expr)argument)
	if !is_passed || !x.is_constant {
		return false
	}
	resolved := sema.call_at(x.session, x.file, call.open.offset + 1)
	if len(resolved.candidates) == 0 {
		return false
	}
	type := sema.base_type(resolved.candidates[0].type)
	if type == nil {
		return false
	}
	procedure := type.variant.(sema.Procedure) or_return
	if at >= len(procedure.parameters) {
		return false
	}
	target := sema.target_of(x.session, procedure.parameters[at]) or_return
	declaring := usages.file_at(x.search, target.path)
	return declaring != nil && target.offset > 0 && declaring.text[target.offset - 1] == '$'
}

@(private)
evaluation_problem :: proc(x: ^Extraction, path: []^ast.Node) -> refactor.Reason {
	if x.effects.calls != "" {
		return fmt.aprintf("it calls '%s', which would be called before the other arguments", x.effects.calls)
	}
	if x.effects.leaves != "" {
		return fmt.aprintf("'%s' would leave the caller instead", x.effects.leaves)
	}
	if x.effects.creates {
		return "it creates a value, which the caller would then have to own"
	}
	if reason := directive_problem(x.value); reason != nil {
		return reason
	}
	if reason := refactor.changes_before_use(x.found, x.effects, x.body.pos.offset, path); reason != "" {
		return reason
	}
	if x.effects.can_panic && !is_always_reached(x, path) {
		return "it is only evaluated sometimes, and could fail when it is not needed"
	}
	return nil
}

@(private = "file")
directive_problem :: proc(value: ^ast.Expr) -> refactor.Reason {
	found: string
	visitor := ast.Visitor {
		data = &found,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if directive, is_directive := node.derived.(^ast.Basic_Directive); is_directive && directive.name != "config" {
				(^string)(visitor.data)^ = directive.name
			}
			return visitor
		},
	}
	ast.walk(&visitor, value)
	if found != "" {
		return fmt.aprintf("'#%s' means something else at the call", found)
	}
	return nil
}

@(private = "file")
is_always_reached :: proc(x: ^Extraction, path: []^ast.Node) -> bool {
	anchor, reason := refactor.anchor_of(path, len(path) - 1)
	if reason != "" || anchor.at != x.body_at + 1 {
		return false
	}
	evaluation := refactor.evaluation_of(path, anchor, len(path) - 1)
	if evaluation.is_conditional || evaluation.is_repeated {
		return false
	}
	for statement in x.body.stmts {
		if cast(^ast.Node)statement == anchor.statement {
			break
		}
		if may_leave(x, statement, statement.end.offset) {
			return false
		}
	}
	before := x.value.pos.offset
	if assignment, is_assignment := anchor.statement.derived.(^ast.Assign_Stmt); is_assignment && before < assignment.op.pos.offset {
		before = assignment.end.offset
	}
	return !may_leave(x, anchor.statement, before)
}

@(private = "file")
may_leave :: proc(x: ^Extraction, statement: ^ast.Node, before: int) -> bool {
	Walk :: struct {
		x:      ^Extraction,
		before: int,
		found:  bool,
	}
	walk := Walk{x = x, before = before}
	visitor := ast.Visitor {
		data = &walk,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			walk := (^Walk)(visitor.data)
			is_over := node.end.offset <= walk.before
			#partial switch value in node.derived {
			case ^ast.Proc_Lit:
				return nil
			case ^ast.Return_Stmt, ^ast.Branch_Stmt, ^ast.Or_Return_Expr, ^ast.Or_Branch_Expr:
				walk.found ||= is_over
			case ^ast.Call_Expr:
				if !is_over {
					break
				}
				type := sema.base_type(refactor.type_of_node(walk.x.found, value.expr))
				if type != nil {
					if procedure, is_procedure := type.variant.(sema.Procedure); is_procedure {
						walk.found ||= procedure.is_diverging
					}
				}
				if ident := identifier_of(value.expr); ident != nil {
					switch ident.name {
					case "assert", "panic", "ensure", "unimplemented", "assertf", "panicf", "ensuref":
						walk.found = true
					}
				}
			}
			return visitor
		},
	}
	ast.walk(&visitor, statement)
	return walk.found
}

@(private = "file")
type_of_value :: proc(x: ^Extraction) -> (type: ^sema.Type, name: string, reason: refactor.Reason) {
	type, name, reason = refactor.written_type(x.found, x.path)
	if reason != nil || name != "" {
		return
	}
	default_name, is_dependent := refactor.context_dependence(x.found, x.value)
	if type == nil {
		name = default_name
	}
	if type == nil && name == "" {
		type = sema.type_between(x.session, x.file, x.value.pos.offset, x.value.end.offset)
		if type == nil {
			return nil, "", "the type of the expression is unknown"
		}
		if basic, is_basic := type.variant.(sema.Basic); is_basic && basic.name != "any" {
			type = sema.default_type(type)
		}
		return
	}
	if is_dependent {
		written := name if type == nil else sema.text_of_type(x.session, type)
		if reason = folding_problem(x, written); reason != nil {
			return nil, "", reason
		}
	}
	return
}

@(private = "file")
folding_problem :: proc(x: ^Extraction, written: string) -> refactor.Reason {
	top := x.value
	#reverse for node in x.path[:len(x.path) - 1] {
		if !refactor.is_expression(node) || !refactor.is_constant(x.found, node) {
			break
		}
		top = cast(^ast.Expr)node
	}
	if ast.unparen_expr(top) == x.value {
		return nil
	}
	whole, is_dependent := refactor.context_dependence(x.found, top)
	if !is_dependent {
		return nil
	}
	is_float := strings.has_prefix(written, "f")
	if is_float && divides_integers(x.found, top) || !is_float && whole == "f64" && written != "rune" {
		return "the constant around it would be computed differently"
	}
	return nil
}

@(private = "file")
divides_integers :: proc(found: ^refactor.Scan, node: ^ast.Expr) -> bool {
	Walk :: struct {
		found:  ^refactor.Scan,
		divides: bool,
	}
	walk := Walk{found = found}
	visitor := ast.Visitor {
		data = &walk,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			walk := (^Walk)(visitor.data)
			if binary, is_binary := node.derived.(^ast.Binary_Expr); is_binary {
				#partial switch binary.op.kind {
				case .Quo, .Mod, .Mod_Mod:
					default_name, _ := refactor.context_dependence(walk.found, binary)
					walk.divides ||= default_name != "f64"
				}
			}
			return visitor
		},
	}
	ast.walk(&visitor, node)
	return walk.divides
}
