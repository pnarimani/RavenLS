package inlay_hints

import "../../lsp"
import "../../sema"
import "../../text"
import "core:odin/ast"
import "core:strings"
import "core:unicode/utf8"

@(private = "file")
LONGEST_TYPE :: 32

@(private = "file")
Declared :: struct {
	ident:  ^ast.Ident,
	symbol: ^sema.Symbol,
	type:   ^sema.Type,
}

@(private)
hint_declaration :: proc(hinting: ^Hinting, declaration: ^ast.Value_Decl) {
	if !declaration.is_mutable || declaration.type != nil || len(declaration.values) == 0 {
		return
	}
	declared := make([]Declared, len(declaration.names), context.temp_allocator)
	shares_a_value := len(declaration.values) != len(declaration.names)
	hints := hinting.ctx.view.settings.hints
	if shares_a_value && .Multiple_Result_Types not_in hints || !shares_a_value && .Declaration_Types not_in hints {
		return
	}
	for name, i in declaration.names {
		declared[i] = declared_by(hinting, name)
	}
	annotation := annotation_of(hinting, declaration, declared)
	for found, i in declared {
		if found.type == nil {
			continue
		}
		value := declaration.values[0 if shares_a_value else i]
		if !shares_a_value && is_obvious(hinting, value) {
			continue
		}
		if shares_a_value && (is_obvious_of_two(hinting, value, i) || is_second_answer(value, i) || found.ident.name == "ok" && is_boolean(found.type)) {
			continue
		}
		add_type_hint(hinting, found, annotation)
	}
}

@(private)
hint_loop :: proc(hinting: ^Hinting, values: []^ast.Expr, expression: ^ast.Expr) {
	is_counting := is_interval(expression)
	for value, i in values {
		written := value
		if unary, is_address := value_as(value, ^ast.Unary_Expr); is_address {
			written = unary.expr
		}
		found := declared_by(hinting, written)
		is_index := i == 1 && sema.is_list_written(hinting.reading, expression)
		if found.type == nil || (is_counting || is_index) && is_plain_int(found.type) || i == 0 && sema.is_type_written(hinting.reading, expression) {
			continue
		}
		add_type_hint(hinting, found, nil)
	}
}

@(private = "file")
declared_by :: proc(hinting: ^Hinting, name: ^ast.Expr) -> (declared: Declared) {
	if name == nil {
		return
	}
	ident, is_ident := name.derived.(^ast.Ident)
	if !is_ident || ident.name == "_" || ident.name == "" {
		return
	}
	symbol := sema.symbol_written(hinting.reading, ident)
	if symbol == nil || symbol.kind != .Variable {
		return
	}
	type := sema.type_of(&hinting.ctx.resolver, symbol)
	if type == nil {
		return
	}
	if basic, is_basic := type.variant.(sema.Basic); is_basic && (basic.name == "" || strings.has_prefix(basic.name, "untyped") || basic.name == "invalid type") {
		return
	}
	return {ident, symbol, type}
}

@(private = "file")
Annotation :: struct {
	edit: text.Edit,
}

@(private = "file")
annotation_of :: proc(hinting: ^Hinting, declaration: ^ast.Value_Decl, declared: []Declared) -> ^Annotation {
	code := hinting.ctx.file.text
	first := declared[0]
	if first.type == nil {
		return nil
	}
	spelled := sema.spell_type(hinting.reading, declaration.pos.offset, first.type)
	if !spelled.is_writable {
		return nil
	}
	for other in declared[1:] {
		if other.type == nil || sema.spell_type(hinting.reading, declaration.pos.offset, other.type).text != spelled.text {
			return nil
		}
	}
	start := declaration.names[len(declaration.names) - 1].end.offset
	colon := skip_blanks(code, start)
	if colon >= len(code) || code[colon] != ':' {
		return nil
	}
	equals := skip_blanks(code, colon + 1)
	if equals >= len(code) || code[equals] != '=' {
		return nil
	}
	annotation := new(Annotation)
	range := text.range_at(code, hinting.ctx.file.lines, start, equals + 1, hinting.ctx.client.encoding)
	annotation.edit = {range, strings.concatenate({": ", spelled.text, " ="})}
	return annotation
}

@(private = "file")
skip_blanks :: proc(code: string, offset: int) -> int {
	at := offset
	for at < len(code) && (code[at] == ' ' || code[at] == '\t') {
		at += 1
	}
	return at
}

@(private = "file")
add_type_hint :: proc(hinting: ^Hinting, declared: Declared, annotation: ^Annotation) {
	position, is_wanted := position_of(hinting, declared.ident.end.offset)
	if !is_wanted {
		return
	}
	offset := declared.ident.pos.offset
	spelled := sema.spell_type(hinting.reading, offset, declared.type)
	whole := spelled.text
	if is_long(spelled.text) {
		spelled = sema.spell_type(hinting.reading, offset, declared.type, is_short = true)
	}
	shown, names := cut(spelled.text, spelled.names)
	hint := lsp.Inlay_Hint {
		position = position,
		kind     = .Type,
		label    = label_parts(hinting, shown, names),
		tooltip  = whole if shown != whole else "",
	}
	if annotation != nil {
		edits := make([]text.Edit, 1)
		edits[0] = annotation.edit
		hint.text_edits = edits
	}
	append(&hinting.hints, hint)
}

@(private = "file")
is_long :: proc(written: string) -> bool {
	return utf8.rune_count_in_string(written) > LONGEST_TYPE
}

@(private)
cut :: proc(written: string, names: []sema.Spelled_Name) -> (string, []sema.Spelled_Name) {
	if !is_long(written) {
		return written, names
	}
	end, runes := 0, 0
	for _, offset in written {
		if runes == LONGEST_TYPE - 1 {
			end = offset
			break
		}
		runes += 1
	}
	kept := 0
	for name in names {
		if name.end <= end {
			kept += 1
		}
	}
	return strings.concatenate({written[:end], "…"}), names[:kept]
}

@(private = "file")
label_parts :: proc(hinting: ^Hinting, written: string, names: []sema.Spelled_Name) -> []lsp.Inlay_Hint_Label_Part {
	parts := make([dynamic]lsp.Inlay_Hint_Label_Part, 0, len(names) * 2 + 2)
	append(&parts, lsp.Inlay_Hint_Label_Part{value = ": "})
	at := 0
	for name in names {
		if name.start > at {
			append(&parts, lsp.Inlay_Hint_Label_Part{value = written[at:name.start]})
		}
		append(&parts, lsp.Inlay_Hint_Label_Part{written[name.start:name.end], location_of_symbol(hinting, name.symbol)})
		at = name.end
	}
	if at < len(written) {
		append(&parts, lsp.Inlay_Hint_Label_Part{value = written[at:]})
	}
	return parts[:]
}

@(private = "file")
is_boolean :: proc(type: ^sema.Type) -> bool {
	basic, is_basic := type.variant.(sema.Basic)
	return is_basic && basic.name == "bool"
}

@(private = "file")
is_plain_int :: proc(type: ^sema.Type) -> bool {
	basic, is_basic := type.variant.(sema.Basic)
	return is_basic && basic.name == "int"
}

@(private = "file")
is_interval :: proc(expression: ^ast.Expr) -> bool {
	binary, is_binary := value_as(expression, ^ast.Binary_Expr)
	return is_binary && (binary.op.kind == .Range_Half || binary.op.kind == .Range_Full || binary.op.kind == .Ellipsis)
}

@(private)
value_as :: proc(expression: ^ast.Expr, $T: typeid) -> (T, bool) {
	written := ast.unparen_expr(expression)
	if written == nil {
		return nil, false
	}
	return written.derived.(T)
}

@(private = "file")
is_second_answer :: proc(value: ^ast.Expr, index: int) -> bool {
	_, is_assertion := value_as(value, ^ast.Type_Assertion)
	_, is_lookup := value_as(value, ^ast.Index_Expr)
	return index == 1 && (is_assertion || is_lookup)
}

@(private = "file")
is_obvious_of_two :: proc(hinting: ^Hinting, value: ^ast.Expr, index: int) -> bool {
	_, is_assertion := value_as(value, ^ast.Type_Assertion)
	return is_assertion && index == 0 && is_obvious(hinting, value)
}

@(private = "file")
is_obvious :: proc(hinting: ^Hinting, expression: ^ast.Expr) -> bool {
	written := ast.unparen_expr(expression)
	if written == nil {
		return false
	}
	#partial switch node in written.derived {
	case ^ast.Basic_Lit, ^ast.Proc_Lit, ^ast.Type_Cast:
		return true
	case ^ast.Ident:
		return node.name == "true" || node.name == "false"
	case ^ast.Comp_Lit:
		return node.type != nil
	case ^ast.Unary_Expr:
		return is_obvious(hinting, node.expr)
	case ^ast.Binary_Expr:
		return is_obvious(hinting, node.left) && is_obvious(hinting, node.right)
	case ^ast.Ternary_If_Expr:
		return is_obvious(hinting, node.x) && is_obvious(hinting, node.y)
	case ^ast.Type_Assertion:
		return node.type != nil && !is_question(node.type)
	case ^ast.Selector_Expr:
		symbol := sema.symbol_written(hinting.reading, node.field)
		return symbol != nil && .Enum_Value in symbol.flags && sema.is_type_written(hinting.reading, node.expr)
	case ^ast.Call_Expr:
		if sema.is_type_written(hinting.reading, node.expr) {
			return true
		}
		return is_allocation(hinting, node)
	}
	return false
}

@(private = "file")
is_question :: proc(type: ^ast.Expr) -> bool {
	unary, is_unary := type.derived.(^ast.Unary_Expr)
	return is_unary && unary.op.kind == .Question
}

@(private = "file")
is_allocation :: proc(hinting: ^Hinting, call: ^ast.Call_Expr) -> bool {
	callee, is_ident := value_as(call.expr, ^ast.Ident)
	if !is_ident || callee.name != "new" && callee.name != "make" || len(call.args) == 0 {
		return false
	}
	return sema.is_type_written(hinting.reading, call.args[0])
}
