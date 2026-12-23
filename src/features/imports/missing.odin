package imports

import "../../index"
import "../../lsp"
import "../../request"
import "../../sema"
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
offer_missing :: proc(ctx: ^request.Context, actions: ^[dynamic]lsp.Code_Action, params: lsp.Code_Action_Params, imported: []syntax.Import) {
	if ctx.view.index == nil {
		return
	}
	path := syntax.path_at(ctx.file, offset_of(ctx, params.range.start), context.temp_allocator)
	base, field := package_in(path)
	if base == nil || is_declared(ctx, base, imported) {
		return
	}
	problem := strings.concatenate({"Undeclared name: ", base.name}, context.temp_allocator)
	solved := find_solved(ctx, params, problem, base.pos.offset, base.end.offset)
	candidates := find_candidates(ctx, base.name, field)
	for candidate, i in candidates {
		edit, is_possible := request.add_import(ctx, ctx.file, candidate.path, candidate.alias)
		if !is_possible {
			return
		}
		edits := make([]lsp.Text_Edit, 1)
		edits[0] = edit
		add_action(ctx, actions, strings.concatenate({"Import \"", candidate.path, "\""}), lsp.QUICK_FIX, edits, solved, is_preferred = i == 0 && (candidate.is_declaring || len(candidates) == 1))
	}
}

@(private)
package_in :: proc(path: []^ast.Node) -> (base: ^ast.Ident, field: string) {
	#reverse for node in path {
		selector := node.derived.(^ast.Selector_Expr) or_continue
		ident := selector.expr.derived.(^ast.Ident) or_break
		return ident, selector.field.name if selector.field != nil else ""
	}
	return
}

@(private)
is_declared :: proc(ctx: ^request.Context, base: ^ast.Ident, imported: []syntax.Import) -> bool {
	for candidate in imported {
		if name_of(candidate) == base.name {
			return true
		}
	}
	return sema.symbol_at(&ctx.resolver, ctx.file, base.pos.offset) != nil
}

@(private)
imports_package :: proc(ctx: ^request.Context, directory, wanted: string) -> bool {
	for path in request.package_files(ctx, directory) {
		file := request.file_at(ctx, path)
		if file == nil {
			continue
		}
		for declaration in syntax.tree(file).imports {
			quoted := syntax.quoted_text(declaration.relpath.text, 0, context.temp_allocator) or_continue
			imported := workspace.resolve_path(ctx.view.settings, directory, quoted.value, context.temp_allocator) or_continue
			if imported == wanted {
				return true
			}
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
		if pkg.is_in_workspace && imports_package(ctx, pkg.directory, own_directory) {
			continue
		}
		append(&candidates, Candidate{
			path            = request.path_to_package(ctx, ctx.file, pkg),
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
		return request.is_import_before(a.path, b.path)
	})
	return candidates[:]
}
