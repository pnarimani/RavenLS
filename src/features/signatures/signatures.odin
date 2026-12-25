package signatures

import "../../documentation"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.signature_help_provider = lsp.Signature_Help_Options {
			trigger_characters   = TRIGGERS,
			retrigger_characters = RETRIGGERS,
		}
	},
}

@(private = "file", rodata)
TRIGGERS := []string{"(", ","}

@(private = "file", rodata)
RETRIGGERS := []string{")", "="}

@(private = "file")
METHODS := []request.Method{request.method("textDocument/signatureHelp", help, follows_program = true)}

@(private = "file")
help :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Signature_Help) {
	offset := request.offset_at(ctx, params.position)
	path := syntax.path_at(ctx.file, offset)
	#reverse for node in path {
		#partial switch inner in node.derived {
		case ^ast.Block_Stmt, ^ast.Struct_Type, ^ast.Proc_Type:
			return nil
		case ^ast.Call_Expr:
			if is_inside(ctx.file.text, inner.open.offset, inner.close.offset, ')', offset) {
				return help_with_call(ctx, inner, offset)
			}
		case ^ast.Comp_Lit:
			if is_inside(ctx.file.text, inner.open.offset, inner.close.offset, '}', offset) {
				if found, is_struct := help_with_literal(ctx, inner, offset); is_struct {
					return found
				}
			}
		}
	}
	return nil
}

@(private = "file")
is_inside :: proc(text: string, open, close: int, closing: byte, offset: int) -> bool {
	is_closed := close > open && close < len(text) && text[close] == closing
	return open < offset && (!is_closed || offset <= close)
}

@(private = "file")
help_with_call :: proc(ctx: ^request.Context, call: ^ast.Call_Expr, offset: int) -> Maybe(lsp.Signature_Help) {
	if directive, is_directive := call.expr.derived.(^ast.Basic_Directive); is_directive {
		return help_with_directive(ctx, call, directive.name, offset)
	}
	open, is_known := sema.call_being_typed(&ctx.resolver, ctx.file, call, offset)
	if !is_known {
		return nil
	}
	if len(open.choices) > 0 {
		return help_with_choices(ctx, call, open)
	}
	if open.callee == nil {
		return nil
	}
	if open.callee.kind == .Builtin {
		return help_with_builtin(ctx, call, open)
	}
	return help_with_generic_type(ctx, call, open)
}

@(private = "file")
help_with_choices :: proc(ctx: ^request.Context, call: ^ast.Call_Expr, open: sema.Open_Call) -> Maybe(lsp.Signature_Help) {
	signatures := make([dynamic]lsp.Signature_Information, 0, len(open.choices))
	active := 0
	for choice, i in open.choices {
		signature, is_procedure := sema.signature_of(&ctx.resolver, choice.type)
		if !is_procedure {
			continue
		}
		if i == open.best {
			active = len(signatures)
		}
		name := choice.symbol.name if choice.symbol != nil else "proc"
		append(&signatures, information_of(ctx, choice, name, signature))
	}
	return finished(signatures[:], active)
}

@(private = "file")
information_of :: proc(ctx: ^request.Context, choice: sema.Choice, name: string, signature: sema.Signature) -> lsp.Signature_Information {
	label: Label
	type, is_written := written_procedure(documentation.value_of(choice.symbol))
	if is_written && is_unresolved(choice.type) {
		write_as_declared(&label, name, choice.symbol.file, type)
	} else {
		write_with_types(&label, name, signature)
	}
	information := information(&label, choice.parameter)
	if choice.symbol != nil && choice.symbol.node != nil {
		describe(ctx, &information, documentation.comment_of(choice.symbol))
	}
	return information
}

@(private = "file")
is_unresolved :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	procedure, _ := base.variant.(sema.Procedure)
	return procedure.is_generic
}

@(private = "file")
write_with_types :: proc(label: ^Label, name: string, signature: sema.Signature) {
	begin_label(label, name)
	end := opening_of(signature.text)
	for parameter in signature.parameters {
		add_text(label, signature.text[end:parameter.start])
		add_parameter(label, signature.text[parameter.start:parameter.end])
		end = parameter.end
	}
	add_text(label, signature.text[end:])
}

@(private = "file")
help_with_literal :: proc(ctx: ^request.Context, literal: ^ast.Comp_Lit, offset: int) -> (help: Maybe(lsp.Signature_Help), is_struct: bool) {
	session := &ctx.resolver
	type := sema.type_between(session, ctx.file, literal.pos.offset, literal.end.offset)
	base := sema.base_type(type)
	if base == nil {
		return
	}
	#partial switch _ in base.variant {
	case sema.Struct, sema.Bit_Field:
	case:
		return
	}
	names := make([dynamic]string)
	label: Label
	begin_label(&label, sema.shown_text_of_type(session, type) if literal.type == nil else syntax.source_of(ctx.file, literal.type))
	add_text(&label, "{")
	for member in sema.members_of(session, type) {
		if len(member.path) > 0 {
			continue
		}
		add_separator(&label, len(names))
		append(&names, member.symbol.name)
		add_parameter(&label, member.symbol.name, ": ", sema.shown_text_of_type(session, sema.type_of(session, member.symbol)))
	}
	add_text(&label, "}")
	if len(names) == 0 {
		return
	}
	signatures := make([]lsp.Signature_Information, 1)
	signatures[0] = information(&label, active_name(literal.elems, ctx.file.text, offset, names[:]))
	return finished(signatures, 0), true
}

@(private = "file")
help_with_generic_type :: proc(ctx: ^request.Context, call: ^ast.Call_Expr, open: sema.Open_Call) -> Maybe(lsp.Signature_Help) {
	symbol := open.callee
	for symbol.alias != nil && symbol.alias != symbol {
		symbol = symbol.alias
	}
	parameters := sema.record_parameters(documentation.value_of(symbol))
	if parameters == nil {
		return nil
	}
	label: Label
	begin_label(&label, open.callee.name)
	add_text(&label, "(")
	names := add_fields(&label, symbol.file, parameters)
	add_text(&label, ")")
	signatures := make([]lsp.Signature_Information, 1)
	signatures[0] = information(&label, active_name(call.args, ctx.file.text, call.open.offset, names, open.argument))
	describe(ctx, &signatures[0], documentation.comment_of(symbol))
	return finished(signatures, 0)
}

@(private = "file")
help_with_builtin :: proc(ctx: ^request.Context, call: ^ast.Call_Expr, open: sema.Open_Call) -> Maybe(lsp.Signature_Help) {
	session := &ctx.resolver
	if written, is_written := documentation.written_signature_of(open.callee.name); is_written {
		return help_with_written(ctx, written, open.argument)
	}
	documented := documentation.symbol_of_builtin(session, open.callee)
	if documented == nil {
		return nil
	}
	members := make([dynamic]^sema.Symbol)
	value := documentation.value_of(documented)
	if value == nil {
		return nil
	}
	if group, is_group := value.derived.(^ast.Proc_Group); is_group {
		for member in group.args {
			if symbol := sema.symbol_at(session, documented.file, member.pos.offset); symbol != nil {
				append(&members, symbol)
			}
		}
	} else {
		append(&members, documented)
	}
	signatures := make([dynamic]lsp.Signature_Information)
	for member in members {
		type := written_procedure(documentation.value_of(member)) or_continue
		label: Label
		names := write_as_declared(&label, open.callee.name, member.file, type)
		single := information(&label, active_name(call.args, ctx.file.text, call.open.offset, names, open.argument))
		text := documentation.explanation_of(.Builtin, member.name)
		describe(ctx, &single, text if text != "" else documentation.comment_of(member))
		append(&signatures, single)
	}
	active := 0
	for signature, i in signatures {
		if signature.active_parameter.? < len(signature.parameters) {
			active = i
			break
		}
	}
	return finished(signatures[:], active)
}

@(private = "file")
help_with_written :: proc(ctx: ^request.Context, written: documentation.Written_Signature, argument: int) -> Maybe(lsp.Signature_Help) {
	label: Label
	begin_label(&label, written.name)
	add_text(&label, "(")
	for parameter, i in written.parameters {
		add_separator(&label, i)
		add_parameter(&label, parameter)
		label.is_open = strings.contains(parameter, "..")
	}
	add_text(&label, ") -> ")
	add_text(&label, written.result)
	signatures := make([]lsp.Signature_Information, 1)
	signatures[0] = information(&label, argument)
	describe(ctx, &signatures[0], documentation.explanation_of(.Builtin, written.name))
	return finished(signatures, 0)
}

@(private = "file")
write_as_declared :: proc(label: ^Label, name: string, file: ^syntax.File, type: ^ast.Proc_Type) -> []string {
	begin_label(label, name)
	add_text(label, "(")
	names := add_fields(label, file, type.params)
	add_text(label, ")")
	if type.results != nil && len(type.results.list) > 0 {
		add_text(label, documentation.results_of(file, type))
	}
	return names
}

@(private = "file")
written_procedure :: proc(value: ^ast.Expr) -> (type: ^ast.Proc_Type, ok: bool) {
	if value == nil {
		return
	}
	#partial switch node in value.derived {
	case ^ast.Proc_Lit:
		return node.type, node.type != nil
	case ^ast.Proc_Type:
		return node, true
	}
	return
}

@(private = "file")
help_with_directive :: proc(ctx: ^request.Context, call: ^ast.Call_Expr, name: string, offset: int) -> Maybe(lsp.Signature_Help) {
	parameters := documentation.parameters_of_directive(name)
	if len(parameters) == 0 {
		return nil
	}
	label: Label
	begin_label(&label, "#")
	add_text(&label, name)
	add_text(&label, "(")
	for parameter, i in parameters {
		add_separator(&label, i)
		add_parameter(&label, parameter)
	}
	add_text(&label, ")")
	signatures := make([]lsp.Signature_Information, 1)
	signatures[0] = information(&label, sema.argument_at(call, ctx.file.text, offset))
	describe(ctx, &signatures[0], documentation.explanation_of(.Directive, name))
	return finished(signatures, 0)
}

@(private = "file")
describe :: proc(ctx: ^request.Context, information: ^lsp.Signature_Information, text: string) {
	if text != "" {
		markup := documentation.preferred_markup(ctx.client.capabilities.text_document.signature_help.signature_information.documentation_format)
		information.documentation = lsp.Markup_Content{markup, documentation.render(text, markup)}
	}
}

@(private = "file")
finished :: proc(signatures: []lsp.Signature_Information, active: int) -> Maybe(lsp.Signature_Help) {
	if len(signatures) == 0 {
		return nil
	}
	return lsp.Signature_Help{signatures, active, signatures[active].active_parameter}
}
