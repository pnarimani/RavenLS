package hover

import "../../documentation"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../workspace"
import "core:odin/ast"
import "core:strings"

@(private)
explain_symbol :: proc(sheet: ^Sheet, subject: ^Subject) {
	session := &subject.ctx.resolver
	symbol := subject.symbol
	subject.call = call_of_callee(subject)
	if explain_ambiguous_call(sheet, subject) {
		return
	}
	if symbol.node == nil {
		explain_universal(sheet, subject)
		return
	}
	append(&sheet.code, documentation.declaration_of(session, symbol))
	if symbol.kind == .Import && symbol.alias == nil {
		explain_import(sheet, subject)
		return
	}
	sheet.text = documentation.comment_of(symbol)
	if sheet.text == "" && symbol.builtin == .Intrinsic {
		sheet.text = documentation.explanation_of(.Intrinsic, symbol.name)
	}
	add_package(sheet, subject)
	add_library(sheet, subject)
	add_overload(sheet, subject)
	add_instance(sheet, subject)
	target := symbol
	for target.alias != nil && target.alias.node != nil && target.alias != target {
		target = target.alias
	}
	if target != symbol {
		append(&sheet.code, "", documentation.declaration_of(session, target))
		if sheet.text == "" {
			sheet.text = documentation.comment_of(target)
		}
	}
	add_value(sheet, subject)
	#partial switch symbol.kind {
	case .Field:
		add_place_of_field(sheet, subject)
	case .Type:
		add_layout(sheet, session, sema.type_of(session, symbol))
	}
	add_exposure(sheet, subject)
}

@(private = "file")
explain_universal :: proc(sheet: ^Sheet, subject: ^Subject) {
	session := &subject.ctx.resolver
	symbol := subject.symbol
	#partial switch symbol.kind {
	case .Builtin:
		sheet.text = documentation.explanation_of(.Builtin, symbol.name)
		if documented := documented_symbol(subject); documented != nil {
			append(&sheet.code, documentation.declaration_of(session, documented))
			if comment := documentation.comment_of(documented); comment != "" {
				sheet.text = comment
			}
		} else {
			append(&sheet.code, symbol.name)
		}
		add_fact(sheet, "Built into the language")
	case .Constant:
		append(&sheet.code, documentation.typed_name(session, symbol))
		add_value(sheet, subject)
		if documented := documented_symbol(subject); documented != nil {
			sheet.text = documentation.comment_of(documented)
		}
	case .Nil:
		append(&sheet.code, symbol.name)
		add_fact(sheet, "%s", documentation.explanation_of(.Keyword, symbol.name))
	case .Type:
		append(&sheet.code, symbol.name)
		if text := documentation.explanation_of(.Type, symbol.name); text != "" {
			add_fact(sheet, "%s", text)
		}
		add_layout(sheet, session, sema.type_of(session, symbol))
	case:
		append(&sheet.code, documentation.typed_name(session, symbol))
		add_exposure(sheet, subject)
	}
}

@(private = "file")
documented_symbol :: proc(subject: ^Subject) -> ^sema.Symbol {
	session := &subject.ctx.resolver
	site, is_declared := sema.declaration_of(session, subject.symbol)
	if !is_declared {
		return nil
	}
	documented := sema.symbol_at(session, site.file, site.start)
	return documented if documented != nil && documented.node != nil else nil
}

@(private = "file")
is_builtin :: proc(symbol: ^sema.Symbol) -> bool {
	declaration, is_declaration := symbol.node.derived.(^ast.Value_Decl)
	return is_declaration && syntax.has_attribute(declaration.attributes[:], "builtin")
}

@(private = "file")
explain_import :: proc(sheet: ^Sheet, subject: ^Subject) {
	session := &subject.ctx.resolver
	site, is_known := sema.package_site(session, subject.symbol.imported)
	if !is_known {
		add_fact(sheet, "There is no such package")
		return
	}
	declared := site.file.text[site.start:site.end]
	directory := subject.symbol.imported.directory
	if declared != directory[strings.last_index_byte(directory, '/') + 1:] {
		add_fact(sheet, "The folder declares `package %s`", declared)
	}
	sheet.text = documentation.comment_of_package(session, subject.symbol.imported)
}

@(private = "file")
call_of_callee :: proc(subject: ^Subject) -> sema.Call {
	#reverse for node in subject.path {
		call, is_call := node.derived.(^ast.Call_Expr)
		if is_call && subject.offset <= call.open.offset {
			found := sema.call_at(&subject.ctx.resolver, subject.ctx.file, call.open.offset + 1)
			return found if found.node == call else {}
		}
		#partial switch parent in node.derived {
		case ^ast.Ident, ^ast.Paren_Expr:
		case ^ast.Selector_Expr:
			if subject.offset < parent.field.pos.offset {
				return {}
			}
		case:
			return {}
		}
	}
	return {}
}

@(private = "file")
written_name :: proc(subject: ^Subject) -> string {
	if len(subject.path) > 0 {
		if ident, is_ident := subject.path[len(subject.path) - 1].derived.(^ast.Ident); is_ident {
			return ident.name
		}
	}
	return subject.symbol.name
}

@(private = "file")
explain_ambiguous_call :: proc(sheet: ^Sheet, subject: ^Subject) -> bool {
	if subject.symbol.kind != .Group || subject.call.outcome != .Ambiguous {
		return false
	}
	session := &subject.ctx.resolver
	for symbol in sema.meanings_at(session, subject.ctx.file, subject.offset) {
		append(&sheet.code, documentation.declaration_of(session, symbol))
	}
	add_fact(sheet, "These procedures of `%s` fit equally well", written_name(subject))
	sheet.text = documentation.comment_of(subject.symbol)
	return true
}

@(private = "file")
add_overload :: proc(sheet: ^Sheet, subject: ^Subject) {
	if subject.call.outcome == .Selected && len(subject.call.candidates) > 1 {
		add_fact(sheet, "Chosen from the %d procedures of `%s`", len(subject.call.candidates), written_name(subject))
	}
}

@(private = "file")
add_package :: proc(sheet: ^Sheet, subject: ^Subject) {
	symbol := subject.symbol
	if symbol.package_ == nil || symbol.kind == .Field || .Enum_Value in symbol.flags {
		return
	}
	if !is_in_directory(subject.ctx.file.path, symbol.package_.directory) {
		add_fact(sheet, "From package `%s`%s", name_of_package(subject.ctx, symbol.package_), ", visible everywhere" if is_builtin(symbol) else "")
	}
}

@(private = "file")
add_library :: proc(sheet: ^Sheet, subject: ^Subject) {
	symbol := subject.symbol
	if symbol.foreign_block == nil {
		return
	}
	from, with := "", ""
	if library := symbol.foreign_block.foreign_library; library != nil && library.pos.offset < library.end.offset {
		from = strings.concatenate({", from the library `", symbol.file.text[library.pos.offset:library.end.offset], "`"})
	}
	if base := sema.base_type(sema.type_of(&subject.ctx.resolver, symbol)); base != nil {
		if procedure, is_procedure := base.variant.(sema.Procedure); is_procedure && procedure.convention != "" {
			with = strings.concatenate({", with the calling convention `", convention_as_written(procedure.convention), "`"})
		}
	}
	add_fact(sheet, "Foreign%s%s", from, with)
}

@(private = "file")
convention_as_written :: proc(convention: string) -> string {
	return "c" if convention == "cdecl" else convention
}

@(private = "file")
is_in_directory :: proc(path, directory: string) -> bool {
	return workspace.is_inside(path, directory) && strings.last_index_byte(path, '/') == len(directory)
}

@(private)
name_of_package :: proc(ctx: ^request.Context, package_: ^sema.Package) -> string {
	if path := workspace.import_path_of(ctx.view.settings, package_.directory); path != "" {
		return path
	}
	site, is_known := sema.package_site(&ctx.resolver, package_)
	return site.file.text[site.start:site.end] if is_known else package_.directory[strings.last_index_byte(package_.directory, '/') + 1:]
}

@(private = "file")
add_instance :: proc(sheet: ^Sheet, subject: ^Subject) {
	session := &subject.ctx.resolver
	symbol := subject.symbol
	if symbol.kind == .Field && symbol.scope != nil && symbol.scope.is_instance {
		written := ""
		if field, is_field := symbol.node.derived.(^ast.Field); is_field && field.type != nil {
			written = symbol.file.text[field.type.pos.offset:field.type.end.offset]
		}
		if text := sema.text_of_type(session, sema.type_of(session, symbol)); text != written {
			add_fact(sheet, "Here: `%s`", text)
		}
		return
	}
	if field, is_field := symbol.node.derived.(^ast.Field); is_field {
		if field.type == nil {
			add_fact(sheet, "Type: `%s`", sema.text_of_type(session, sema.type_of(session, symbol)))
			return
		}
		if _, is_variadic := field.type.derived.(^ast.Ellipsis); is_variadic {
			add_fact(sheet, "Here: `%s`", sema.text_of_type(session, sema.type_of(session, symbol)))
			return
		}
	}
	if subject.call.outcome != .Selected || !is_generic_procedure(sema.type_of(session, symbol)) {
		return
	}
	if signature, is_known := sema.signature_of(session, subject.call.candidates[0].type); is_known {
		add_fact(sheet, "Here: `%s`", signature.text)
	}
}

@(private = "file")
is_generic_procedure :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	procedure, _ := base.variant.(sema.Procedure)
	return procedure.is_generic
}

@(private = "file")
add_exposure :: proc(sheet: ^Sheet, subject: ^Subject) {
	session := &subject.ctx.resolver
	steps := make([dynamic]string)
	path: []^sema.Symbol
	if exposure, is_exposed := sema.exposure_at(session, subject.ctx.file, subject.offset); is_exposed {
		if exposure.variable != nil {
			append(&steps, using_text(session, exposure.variable))
		} else {
			file := subject.ctx.file
			append(&steps, strings.concatenate({"`using ", file.text[exposure.expression.pos.offset:exposure.expression.end.offset], "`"}))
		}
		path = exposure.path
	} else if selector := selector_of(subject); selector != nil && subject.symbol.kind == .Field {
		left := sema.type_between(session, subject.ctx.file, selector.expr.pos.offset, selector.expr.end.offset)
		path = sema.path_to_member(session, left, subject.symbol.name)
	}
	for field in path {
		append(&steps, using_text(session, field))
	}
	if len(steps) > 0 {
		add_fact(sheet, "Through %s", strings.join(steps[:], ", "))
	}
}

@(private = "file")
using_text :: proc(session: ^sema.Session, symbol: ^sema.Symbol) -> string {
	declaration := documentation.declaration_of(session, symbol)
	first_line, _, _ := strings.partition(declaration, "\n")
	return strings.concatenate({"`", first_line, "`"})
}

@(private)
selector_of :: proc(subject: ^Subject) -> ^ast.Selector_Expr {
	if len(subject.path) < 2 {
		return nil
	}
	selector, is_selector := subject.path[len(subject.path) - 2].derived.(^ast.Selector_Expr)
	return selector if is_selector && selector.field == subject.path[len(subject.path) - 1] else nil
}
