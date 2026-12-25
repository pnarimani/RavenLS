package semantic_tokens

import "../../request"
import "../../sema"
import "../../workspace"
import "core:odin/ast"
import "core:os"
import "core:strings"

@(private)
Classifier :: struct {
	ctx:       ^request.Context,
	libraries: [2]string,
}

@(private)
classifier_for :: proc(ctx: ^request.Context) -> (classifier: Classifier) {
	classifier.ctx = ctx
	root := strings.trim_right(ctx.view.settings.odin_root, `/\`)
	base, _ := os.join_path({root, "base"}, context.allocator)
	core, _ := os.join_path({root, "core"}, context.allocator)
	classifier.libraries = {base, core}
	return
}

@(private)
classify :: proc(classifier: ^Classifier, symbol: ^sema.Symbol) -> (kind: Kind, modifiers: Modifiers, is_shown: bool) {
	switch symbol.kind {
	case .Invalid, .Nil, .Asm:
		return
	case .Constant:
		if .Enum_Value in symbol.flags {
			kind = .Enum_Member
		} else if .Polymorphic in symbol.flags {
			kind = .Type_Parameter
		} else if symbol.node == nil && (symbol.name == "true" || symbol.name == "false") {
			return
		} else {
			kind, modifiers = .Variable, {.Readonly}
		}
	case .Variable:
		kind = .Variable
		if is_static(symbol) {
			modifiers += {.Static}
		}
		if _, is_fixed := sema.attribute_of(symbol, "rodata"); is_fixed || is_bound_by_value(symbol) {
			modifiers += {.Readonly}
		}
	case .Parameter:
		kind = .Parameter
		if .Result not_in symbol.flags {
			modifiers = {.Readonly}
		}
	case .Field:
		kind = .Property
	case .Type:
		kind = kind_of_type(classifier, symbol)
	case .Procedure, .Group, .Builtin:
		kind = .Function
	case .Import, .Library:
		kind = .Namespace
	case .Label:
		kind = .Label
	}
	if _, is_deprecated := sema.attribute_of(symbol, "deprecated"); is_deprecated {
		modifiers += {.Deprecated}
	}
	modifiers += library_modifiers(classifier, symbol)
	return kind, modifiers, true
}

@(private)
library_modifiers :: proc(classifier: ^Classifier, symbol: ^sema.Symbol) -> Modifiers {
	if symbol.node == nil && symbol.ident == nil {
		return {.Default_Library}
	}
	declared_in := symbol.imported if symbol.kind == .Import else symbol.package_
	if declared_in == nil {
		return {}
	}
	for library in classifier.libraries {
		if workspace.is_inside(declared_in.directory, library) {
			return {.Default_Library}
		}
	}
	return {}
}

@(private = "file")
is_bound_by_value :: proc(symbol: ^sema.Symbol) -> bool {
	if symbol.node == nil {
		return false
	}
	#partial switch node in symbol.node.derived {
	case ^ast.Range_Stmt:
		return symbol.index < len(node.vals) && !is_address(node.vals[symbol.index])
	case ^ast.Unroll_Range_Stmt:
		return true
	case ^ast.Type_Switch_Stmt:
		tag, is_tag := node.tag.derived.(^ast.Assign_Stmt)
		return is_tag && len(tag.lhs) > 0 && !is_address(tag.lhs[0])
	}
	return false
}

@(private = "file")
is_address :: proc(expression: ^ast.Expr) -> bool {
	unary, is_unary := expression.derived.(^ast.Unary_Expr)
	return is_unary && unary.op.kind == .And
}

@(private = "file")
is_static :: proc(symbol: ^sema.Symbol) -> bool {
	if symbol.scope != nil && symbol.scope.kind == .File || symbol.foreign_block != nil {
		return true
	}
	_, is_kept := sema.attribute_of(symbol, "static")
	_, is_per_thread := sema.attribute_of(symbol, "thread_local")
	return is_kept || is_per_thread
}

@(private = "file")
kind_of_type :: proc(classifier: ^Classifier, symbol: ^sema.Symbol) -> Kind {
	if .Polymorphic in symbol.flags && symbol.generic != symbol {
		return .Type_Parameter
	}
	type := sema.type_of(&classifier.ctx.resolver, symbol)
	if type == nil {
		return .Type
	}
	if named, is_named := type.variant.(sema.Named); is_named && named.base != nil {
		type = named.base
	}
	#partial switch _ in type.variant {
	case sema.Struct:
		return .Struct
	case sema.Enum:
		return .Enum
	}
	return .Type
}
