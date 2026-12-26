package hover

import "../../sema"
import "../../syntax"
import "../../trace"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private = "file")
MAX_EXPRESSION_LENGTH :: 60

@(private)
explain_config :: proc(sheet: ^Sheet, subject: ^Subject) -> bool {
	call := config_call(subject.path)
	if call == nil {
		return false
	}
	append(&sheet.code, source_of(subject, call))
	value := sema.value_between(&subject.ctx.resolver, subject.ctx.file, call.pos.offset, call.end.offset)
	add_configured_value(sheet, subject, call, subject.ctx.file.text, value)
	return true
}

@(private)
explain_expression :: proc(sheet: ^Sheet, subject: ^Subject) {
	trace.zone("hover: explain expression")
	if len(subject.path) == 0 {
		return
	}
	node := subject.path[len(subject.path) - 1]
	#partial switch literal in node.derived {
	case ^ast.Basic_Lit:
		explain_literal(sheet, subject, literal)
	case ^ast.Binary_Expr, ^ast.Unary_Expr, ^ast.Call_Expr, ^ast.Index_Expr, ^ast.Matrix_Index_Expr, ^ast.Slice_Expr, ^ast.Paren_Expr, ^ast.Deref_Expr, ^ast.Comp_Lit, ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr, ^ast.Or_Else_Expr, ^ast.Or_Return_Expr, ^ast.Or_Branch_Expr, ^ast.Type_Assertion, ^ast.Type_Cast, ^ast.Auto_Cast, ^ast.Selector_Expr, ^ast.Selector_Call_Expr, ^ast.Implicit_Selector_Expr, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Fixed_Capacity_Dynamic_Array_Type, ^ast.Map_Type, ^ast.Matrix_Type, ^ast.Bit_Set_Type, ^ast.Distinct_Type, ^ast.Tag_Expr:
		explain_type_of(sheet, subject, node)
	}
}

@(private = "file")
explain_type_of :: proc(sheet: ^Sheet, subject: ^Subject, node: ^ast.Node) {
	session := &subject.ctx.resolver
	file := subject.ctx.file
	type := sema.type_between(session, file, node.pos.offset, node.end.offset)
	if type == nil {
		return
	}
	written, source := sema.shown_text_of_type(session, type), source_of(subject, node)
	if written == source {
		append(&sheet.code, written)
		add_layout(sheet, session, type)
		return
	}
	is_short := len(source) <= MAX_EXPRESSION_LENGTH && !strings.contains_rune(source, '\n')
	append(&sheet.code, strings.concatenate({source, ": ", written}) if is_short else written)
	if text := described_value(sema.value_between(session, file, node.pos.offset, node.end.offset), source); text != "" {
		add_fact(sheet, "Value: %s", text)
	}
}

@(private = "file")
explain_literal :: proc(sheet: ^Sheet, subject: ^Subject, literal: ^ast.Basic_Lit) {
	source := source_of(subject, literal)
	value := sema.value_between(&subject.ctx.resolver, subject.ctx.file, literal.pos.offset, literal.end.offset)
	#partial switch literal.tok.kind {
	case .Integer:
		add_fact(sheet, "Untyped integer")
	case .Float:
		add_fact(sheet, "Untyped float")
	case .Imag:
		add_fact(sheet, "Untyped complex number or quaternion")
	case .Rune:
		if number, is_known := value.(i128); is_known {
			add_fact(sheet, "Untyped rune")
			add_fact(sheet, "`U+%04X`, `%d`", number, number)
		}
		return
	case .String:
		if text, is_known := value.(string); is_known {
			add_fact(sheet, "Untyped string, %s", byte_count(i64(len(text))))
		}
		return
	}
	if text := described_value(value, source); text != "" {
		add_fact(sheet, "Value: %s", text)
	}
}

@(private = "file")
config_call :: proc(path: []^ast.Node) -> ^ast.Call_Expr {
	#reverse for node in path {
		if call, is_call := node.derived.(^ast.Call_Expr); is_call {
			return call if is_config(call) else nil
		}
	}
	return nil
}

@(private)
is_config :: proc(call: ^ast.Call_Expr) -> bool {
	directive, is_directive := call.expr.derived.(^ast.Basic_Directive)
	return is_directive && directive.name == "config" && len(call.args) > 0
}

@(private)
add_configured_value :: proc(sheet: ^Sheet, subject: ^Subject, call: ^ast.Call_Expr, code: string, value: sema.Value) {
	name := code[call.args[0].pos.offset:call.args[0].end.offset]
	text := described_value(value, "")
	if text == "" {
		return
	}
	for define in subject.ctx.view.settings.defines {
		if define.name == name {
			add_fact(sheet, "Value: %s, set by the define `%s`", text, name)
			return
		}
	}
	add_fact(sheet, "Value: %s, unless `-define:%s=...` changes it", text, name)
}

@(private = "file")
source_of :: proc(subject: ^Subject, node: ^ast.Node) -> string {
	return syntax.source_of(subject.ctx.file, node)
}

@(private)
byte_count :: proc(size: i64) -> string {
	return "1 byte" if size == 1 else fmt.aprintf("%d bytes", size)
}
