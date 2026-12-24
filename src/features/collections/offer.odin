package collections

import "../../lsp"
import "../../request"
import "../../syntax"
import "../../workspace"
import "core:encoding/json"
import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:slice"
import "core:strings"

@(private)
offer_collections :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.QUICK_FIX, params.ctx.only) || !can_run_commands(ctx.client) || ctx.view.index == nil {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	actions := make([dynamic]lsp.Code_Action)
	offered := make([dynamic]string, context.temp_allocator)
	for use in list_uses(syntax.tree(ctx.file)) {
		first, last := use.first, use.literal.pos.offset + len(use.literal.text)
		if first > end || start > last {
			continue
		}
		path := syntax.quoted_text(use.literal.text, use.literal.pos.offset) or_continue
		name, inside := split_import(path.value) or_continue
		if is_configured(ctx, name) || slice.contains(offered[:], name) {
			continue
		}
		append(&offered, name)
		problem := fmt.tprintf("Unknown library collection: '%s'", name)
		add_actions(ctx, &actions, name, inside, use.is_library, request.find_solved(ctx, params, problem, first, last))
	}
	return actions[:]
}

@(private = "file")
Use :: struct {
	first:      int,
	literal:    tokenizer.Token,
	is_library: bool,
}

@(private = "file")
list_uses :: proc(tree: ^ast.File) -> []Use {
	uses := make([dynamic]Use, context.temp_allocator)
	for declaration in tree.imports {
		append(&uses, Use{declaration.pos.offset, declaration.relpath, false})
	}
	for statement in tree.decls {
		add_libraries(&uses, statement)
	}
	return uses[:]
}

@(private = "file")
add_libraries :: proc(uses: ^[dynamic]Use, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Foreign_Import_Decl:
		for path in node.fullpaths {
			if literal, is_literal := path.derived.(^ast.Basic_Lit); is_literal {
				append(uses, Use{node.pos.offset if len(node.fullpaths) == 1 else literal.pos.offset, literal.tok, true})
			}
		}
	case ^ast.When_Stmt:
		add_libraries(uses, node.body)
		add_libraries(uses, node.else_stmt)
	case ^ast.Block_Stmt:
		for inner in node.stmts {
			add_libraries(uses, inner)
		}
	}
}

@(private = "file")
can_run_commands :: proc(client: ^lsp.Client) -> bool {
	capabilities := client.capabilities
	return capabilities.workspace.execute_command != nil || capabilities.text_document.code_action.literal_support != nil
}

@(private = "file")
split_import :: proc(path: string) -> (name, inside: string, ok: bool) {
	colon := strings.index_byte(path, ':')
	if colon < 0 {
		return
	}
	name, inside = path[:colon], path[colon + 1:]
	is_path := inside != "" && inside[0] != '/' && !strings.contains_rune(inside, '\\')
	return name, inside, is_path && workspace.is_collection_name(name)
}

@(private = "file")
is_configured :: proc(ctx: ^request.Context, name: string) -> bool {
	for collection in ctx.view.settings.collections {
		if collection.name == name {
			return true
		}
	}
	return false
}

@(private = "file")
add_actions :: proc(ctx: ^request.Context, actions: ^[dynamic]lsp.Code_Action, name, inside: string, is_library: bool, solved: []lsp.Diagnostic) {
	config := workspace.locate_config(ctx.view.settings.roots, ctx.file.path, context.temp_allocator) or_else {}
	if _, outcome := workspace.add_collection(config.content, name, "", context.temp_allocator); outcome != .Added {
		return
	}
	folders := find_folders(ctx, name, inside, is_library, config.directory)
	for folder in folders {
		title := fmt.aprintf(`Add collection "%s": "%s"`, name, folder.relative)
		append(actions, lsp.Code_Action {
			title        = title,
			kind         = lsp.QUICK_FIX,
			diagnostics  = solved,
			is_preferred = len(folders) == 1 && folder.has_target,
			command      = lsp.Command{title, COMMAND, arguments_of({{ctx.file.uri}, name, folder.path})},
		})
	}
}

@(private = "file")
arguments_of :: proc(addition: Addition) -> []json.Value {
	encoded, _ := json.marshal(addition, allocator = context.temp_allocator)
	arguments := make([]json.Value, 1)
	arguments[0], _ = json.parse(encoded)
	return arguments
}
