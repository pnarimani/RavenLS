package links

import "../../files"
import "../../lsp"
import "../../request"
import "../../syntax"
import "../../workspace"
import "core:odin/ast"
import "core:os"
import "core:strings"

FEATURE := request.Feature {
	methods   = METHODS,
	advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.document_link_provider = lsp.Resolve_Options{}
	},
}

@(private)
METHODS := []request.Method{request.method("textDocument/documentLink", find_links)}

@(private)
SYSTEM_LIBRARY :: "system:"

@(private)
Search :: struct {
	ctx:       ^request.Context,
	directory: string,
	links:     [dynamic]lsp.Document_Link,
}

@(private)
find_links :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []lsp.Document_Link {
	search := Search{ctx, files.directory_in_editor(ctx.view.root.store, ctx.view.settings, ctx.file), make([dynamic]lsp.Document_Link)}
	tree := syntax.tree(ctx.file)
	for declaration in tree.imports {
		if request.is_cancelled(ctx) {
			return nil
		}
		if quoted, is_quoted := syntax.quoted_text(declaration.relpath.text, declaration.relpath.pos.offset); is_quoted {
			add_package(&search, quoted)
		}
	}
	if !strings.contains(ctx.file.text, "foreign import") && !strings.contains_rune(ctx.file.text, '#') {
		return search.links[:]
	}
	visitor := ast.Visitor{visit, &search}
	for declaration in tree.decls {
		if request.is_cancelled(ctx) {
			return nil
		}
		syntax.walk_with_bodies(&visitor, ctx.file, declaration, syntax.PARSE_AGAIN)
	}
	return search.links[:]
}

@(private)
visit :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	search := (^Search)(visitor.data)
	#partial switch value in node.derived {
	case ^ast.Foreign_Import_Decl:
		for path in value.fullpaths {
			add_libraries(search, path)
		}
	case ^ast.Call_Expr:
		directive := value.expr.derived.(^ast.Basic_Directive) or_break
		if len(value.args) == 0 {
			break
		}
		switch directive.name {
		case "load", "load_directory", "load_hash", "exists":
			if quoted, is_quoted := syntax.quoted_expression(value.args[0]); is_quoted {
				add_file(search, quoted)
			}
		}
	}
	return visitor
}

@(private)
add_libraries :: proc(search: ^Search, path: ^ast.Expr) {
	#partial switch value in path.derived {
	case ^ast.Paren_Expr:
		add_libraries(search, value.expr)
	case ^ast.Ternary_When_Expr:
		add_libraries(search, value.x)
		add_libraries(search, value.y)
	case ^ast.Ternary_If_Expr:
		add_libraries(search, value.x)
		add_libraries(search, value.y)
	case ^ast.Basic_Lit:
		quoted, is_quoted := syntax.quoted_expression(path)
		if is_quoted && !strings.has_prefix(quoted.value, SYSTEM_LIBRARY) && !os.is_absolute_path(quoted.value) {
			add_file(search, quoted)
		}
	}
}

@(private)
add_package :: proc(search: ^Search, quoted: syntax.Quoted) {
	if os.is_absolute_path(quoted.value) {
		return
	}
	directory, is_known := workspace.resolve_path(search.ctx.view.settings, search.directory, quoted.value, context.temp_allocator)
	if !is_known {
		return
	}
	files := request.package_files(search.ctx, directory)
	if len(files) > 0 {
		add(search, quoted, main_file_of(directory, files))
	}
}

@(private)
main_file_of :: proc(directory: string, files: []string) -> string {
	named := strings.concatenate({os.base(directory), ".odin"}, context.temp_allocator)
	for name in ([]string{named, "doc.odin"}) {
		for path in files {
			if os.base(path) == name {
				return path
			}
		}
	}
	return files[0]
}

@(private)
add_file :: proc(search: ^Search, quoted: syntax.Quoted) {
	path, is_known := workspace.resolve_path(search.ctx.view.settings, search.directory, quoted.value, context.temp_allocator)
	if is_known && workspace.exists(path) {
		add(search, quoted, path)
	}
}

@(private)
add :: proc(search: ^Search, quoted: syntax.Quoted, path: string) {
	range := request.range_of(search.ctx, search.ctx.file, quoted.start, quoted.end)
	append(&search.links, lsp.Document_Link{range, files.uri_in_editor(search.ctx.view.root.store, path)})
}
