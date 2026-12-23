package imports

import "../../index"
import "../../lsp"
import "../../request"
import "../../syntax"
import "../../workspace"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Candidate :: struct {
	path, alias:     string,
	directory:       string,
	is_declaring:    bool,
	is_in_workspace: bool,
}

@(private)
offer_missing :: proc(ctx: ^request.Context, actions: ^[dynamic]lsp.Code_Action, position: lsp.Position, imported: []syntax.Import) {
	if ctx.view.index == nil {
		return
	}
	path := syntax.path_at(ctx.file, request.offset_at(ctx, position), context.temp_allocator)
	name, field := missing_package_in(path)
	if name == "" || is_declared(ctx, path[0], name, imported) {
		return
	}
	for candidate in find_candidates(ctx, name, field) {
		edit, is_possible := request.add_import(ctx, ctx.file, candidate.path, candidate.alias)
		if !is_possible {
			return
		}
		edits := make([]lsp.Text_Edit, 1)
		edits[0] = edit
		add_action(ctx, actions, strings.concatenate({"Import \"", candidate.path, "\""}), lsp.QUICK_FIX, edits)
	}
}

@(private)
missing_package_in :: proc(path: []^ast.Node) -> (name, field: string) {
	#reverse for node in path {
		selector := node.derived.(^ast.Selector_Expr) or_continue
		base := selector.expr.derived.(^ast.Ident) or_break
		return base.name, selector.field.name if selector.field != nil else ""
	}
	return
}

@(private)
is_declared :: proc(ctx: ^request.Context, enclosing: ^ast.Node, name: string, imported: []syntax.Import) -> bool {
	for candidate in imported {
		if name_of(candidate) == name {
			return true
		}
	}
	for declaration in syntax.tree(ctx.file).decls {
		#partial switch node in declaration.derived {
		case ^ast.Value_Decl:
			if contains_name(node.names, name) {
				return true
			}
		case ^ast.Foreign_Import_Decl:
			if node.name != nil && node.name.name == name {
				return true
			}
		}
	}
	if declares_inside(enclosing, name) {
		return true
	}
	for declaration in index.declarations_in_package(ctx.view.index, workspace.directory_of(ctx.file.path), context.temp_allocator) {
		is_visible := .File_Private not_in declaration.flags && declaration.path != ctx.file.path
		if is_visible && declaration.name == name {
			return true
		}
	}
	return false
}

@(private)
declares_inside :: proc(enclosing: ^ast.Node, name: string) -> bool {
	Search :: struct {
		name:     string,
		is_found: bool,
	}
	visit :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
		search := (^Search)(visitor.data)
		if node == nil || search.is_found {
			return nil
		}
		#partial switch value in node.derived {
		case ^ast.Value_Decl:
			search.is_found = contains_name(value.names, search.name)
		case ^ast.Field:
			search.is_found = contains_name(value.names, search.name)
		case ^ast.Range_Stmt:
			search.is_found = contains_name(value.vals, search.name)
		case ^ast.Inline_Range_Stmt:
			search.is_found = contains_name({value.val0, value.val1}, search.name)
		case ^ast.Assign_Stmt:
			search.is_found = value.op.kind == .In && contains_name(value.lhs, search.name)
		}
		return visitor
	}
	search := Search{name, false}
	visitor := ast.Visitor{visit, &search}
	ast.walk(&visitor, enclosing)
	return search.is_found
}

@(private)
contains_name :: proc(names: []^ast.Expr, name: string) -> bool {
	for candidate in names {
		if candidate == nil {
			continue
		}
		expression := candidate
		if reference, is_reference := expression.derived.(^ast.Unary_Expr); is_reference && reference.expr != nil {
			expression = reference.expr
		}
		if ident, is_ident := expression.derived.(^ast.Ident); is_ident && ident.name == name {
			return true
		}
	}
	return false
}

@(private)
find_candidates :: proc(ctx: ^request.Context, name, field: string) -> []Candidate {
	own_directory := workspace.directory_of(ctx.file.path)
	candidates := make([dynamic]Candidate)
	for pkg in index.packages(ctx.view.index, name, context.temp_allocator) {
		is_named := pkg.import_name == name || pkg.import_name == "" && pkg.name == name
		if !is_named || !pkg.is_for_target || pkg.directory == own_directory {
			continue
		}
		append(&candidates, Candidate{
			path            = pkg.import_path if pkg.import_path != "" else workspace.relative_path(own_directory, pkg.directory),
			alias           = name if pkg.import_name == "" else "",
			directory       = pkg.directory,
			is_in_workspace = pkg.is_in_workspace,
		})
	}
	if field != "" && len(candidates) > 1 {
		for declaration in index.exported(ctx.view.index, {name = field, from = ctx.file.path}, context.temp_allocator) {
			for &candidate in candidates {
				candidate.is_declaring ||= candidate.directory == declaration.pkg.directory
			}
		}
	}
	slice.sort_by(candidates[:], proc(a, b: Candidate) -> bool {
		if a.is_declaring != b.is_declaring {
			return a.is_declaring
		}
		if a.is_in_workspace != b.is_in_workspace {
			return a.is_in_workspace
		}
		a_place, b_place := request.place_of_import(a.path), request.place_of_import(b.path)
		return a_place < b_place || a_place == b_place && a.path < b.path
	})
	return candidates[:]
}
