package request

import "../index"
import "../sema"
import "../syntax"
import "../workspace"
import "core:odin/ast"
import "core:os"
import "core:strings"

Candidates :: struct {
	index:        ^index.Snapshot,
	with_untaken: bool,
	is_waiting:   bool,
}

@(private)
Reach :: struct {
	is_ready:   bool,
	is_waiting: bool,
	assumed:    index.Assumptions,
	others:     [dynamic]^workspace.Settings,
	branches:   map[syntax.File_Id][]Span,
	verdicts:   map[Verdict_Of]bool,
}

@(private)
Span :: struct {
	start, end: int,
}

@(private)
Verdict_Of :: struct {
	path:          string,
	name:          string,
	offset:        int,
	configuration: int,
}

candidates :: proc(ctx: ^Context) -> Candidates {
	reach := reach_of(ctx)
	found, is_ready := index_for(ctx, ctx.view.settings)
	if !is_ready {
		found = ctx.view.index
	}
	return {found, len(reach.assumed) > 0, reach.is_waiting}
}

is_available :: proc(ctx: ^Context, declaration: ^index.Declaration) -> bool {
	reach := reach_of(ctx)
	settings := ctx.view.settings
	if !is_declared_for(ctx, declaration, settings) {
		return false
	}
	if _, is_trusted := index_for(ctx, settings); !is_trusted && !compiles_here(ctx, declaration) {
		return false
	}
	for other in reach.others {
		if .Restricted in declaration.flags && !exists_in(ctx, other, declaration.pkg.directory, declaration.name) {
			return false
		}
	}
	return true
}

is_package_available :: proc(ctx: ^Context, directory: string) -> bool {
	reach := reach_of(ctx)
	settings := ctx.view.settings
	if _, is_trusted := index_for(ctx, settings); !is_trusted && !is_package_compiled_here(ctx, settings, directory) {
		return false
	}
	for other in reach.others {
		if found, is_ready := index_for(ctx, other); is_ready {
			pkg := index.find_package(found, directory) or_return
			if !pkg.is_for_target {
				return false
			}
		} else if !is_package_compiled_here(ctx, other, directory) {
			return false
		}
	}
	return true
}

is_symbol_available :: proc(ctx: ^Context, symbol: ^sema.Symbol, is_local := false) -> bool {
	if symbol.file == nil || symbol.ident == nil {
		return true
	}
	reach := reach_of(ctx)
	file := symbol.file
	offset := symbol.ident.pos.offset
	spans := branches_of(ctx, file)
	is_branched := is_within(spans, offset)
	if len(spans) > 0 && (is_local || is_branched) {
		path := syntax.path_at(file, offset, context.temp_allocator)
		if !index.is_present(file, symbol.name, path, ctx.view.settings, reach.assumed, outside_of(ctx), is_local) {
			return false
		}
	}
	if is_local || symbol.kind == .Import || symbol.kind == .Label {
		return true
	}
	if !is_branched && workspace.is_for_every_target(os.base(file.path), syntax.tree(file).tags[:]) {
		return true
	}
	for other in reach.others {
		if !exists_in(ctx, other, workspace.directory_of(file.path), symbol.name) {
			return false
		}
	}
	return true
}

gated_declarations :: proc(ctx: ^Context, directory: string, allocator := context.allocator) -> []index.Declaration {
	found := make([dynamic]index.Declaration, allocator)
	source := candidates(ctx)
	if !source.with_untaken || source.index == nil {
		return found[:]
	}
	hidden := index.Flags{.Builtin}
	if directory != workspace.directory_of(ctx.file.path) {
		hidden += {.Package_Private, .File_Private, .Test}
	}
	for &declaration in index.declarations_in_package(source.index, directory, context.temp_allocator, with_untaken = true) {
		if declaration.flags & hidden != {} || .File_Private in declaration.flags && declaration.path != ctx.file.path {
			continue
		}
		if declaration.flags & {.Gated, .Untaken} != {} && is_available(ctx, &declaration) {
			append(&found, declaration)
		}
	}
	return found[:]
}

@(private)
reach_of :: proc(ctx: ^Context) -> ^Reach {
	reach := &ctx.reach
	if reach.is_ready {
		return reach
	}
	reach.is_ready = true
	if ctx.file == nil {
		return reach
	}
	settings := ctx.view.settings
	name := os.base(ctx.file.path)
	tags := syntax.tree(ctx.file).tags[:]
	path: []^ast.Node
	if offset, has_cursor := ctx.cursor.?; has_cursor && strings.contains(ctx.file.text, "when") {
		path = syntax.path_at(ctx.file, offset, context.temp_allocator)
		index.assume_along(&reach.assumed, ctx.file, path, settings, outside_of(ctx))
	}
	modes := make(index.Assumptions)
	for key, is_true in reach.assumed {
		if !strings.contains(key, "\x00") {
			modes[key] = is_true
		}
	}
	other_builds: for i in 0 ..< settings.project_count {
		other := workspace.settings_of_configuration(settings, i)
		if workspace.is_same_platform(&other.configuration, &settings.configuration) || !workspace.belongs_to_target(name, tags, other.target) {
			continue
		}
		for known in reach.others {
			if workspace.is_same_platform(&known.configuration, &other.configuration) {
				continue other_builds
			}
		}
		if index.is_present(ctx.file, "", path, other, modes, outside_of(ctx), reads_defines = true) {
			append(&reach.others, other)
		}
	}
	index_for(ctx, settings)
	for other in reach.others {
		index_for(ctx, other)
	}
	return reach
}

@(private = "file")
index_for :: proc(ctx: ^Context, settings: ^workspace.Settings) -> (found: ^index.Snapshot, is_ready: bool) {
	owner := settings.owner if settings.owner != nil else settings
	if workspace.is_same_platform(&settings.configuration, &owner.configuration) {
		return ctx.view.index, ctx.view.index != nil
	}
	for &platform in ctx.view.platforms {
		if workspace.is_same_platform_target(platform.target, workspace.subtarget_of(&settings.configuration), settings.target) && platform.index != nil {
			return platform.index, true
		}
	}
	if !ctx.reach.is_waiting && ctx.output.wanted != nil && ctx.view.index != nil {
		ctx.output.wanted(ctx.output.data, settings.configuration_index)
	}
	ctx.reach.is_waiting = true
	return nil, false
}

@(private = "file")
is_declared_for :: proc(ctx: ^Context, declaration: ^index.Declaration, settings: ^workspace.Settings) -> bool {
	if declaration.flags & {.Gated, .Untaken} == {} {
		return true
	}
	if .Untaken in declaration.flags && len(ctx.reach.assumed) == 0 {
		return false
	}
	key := Verdict_Of{declaration.path, declaration.name, declaration.name_start, settings.configuration_index}
	if verdict, is_known := ctx.reach.verdicts[key]; is_known {
		return verdict
	}
	verdict := false
	if file := file_at(ctx, declaration.path); file != nil && declaration.name_start <= len(file.text) {
		path := syntax.path_at(file, declaration.name_start, context.temp_allocator)
		verdict = index.is_present(file, declaration.name, path, settings, ctx.reach.assumed, outside_of(ctx))
	}
	ctx.reach.verdicts[key] = verdict
	return verdict
}

@(private = "file")
exists_in :: proc(ctx: ^Context, settings: ^workspace.Settings, directory, name: string) -> bool {
	found, is_ready := index_for(ctx, settings)
	if !is_ready {
		return is_drafted_in(ctx, settings, directory, name)
	}
	for &declaration in index.restricted_declarations_named(found, directory, name, context.temp_allocator) {
		if is_declared_for(ctx, &declaration, settings) {
			return true
		}
	}
	return false
}

@(private = "file")
outside_of :: proc(ctx: ^Context) -> index.Outside {
	return {ctx, proc(data: rawptr, from: ^syntax.File, alias, name: string) -> (^syntax.File, bool) {
		ctx := (^Context)(data)
		if ctx.view.index == nil {
			return nil, false
		}
		directory := workspace.directory_of(from.path)
		if alias != "" {
			found := false
			for imported in syntax.list_imports(from, context.temp_allocator) {
				if import_name_of(imported) == alias {
					directory, found = workspace.resolve_import(ctx.view.settings, directory, imported.path, context.temp_allocator)
					break
				}
			}
			if !found {
				return nil, false
			}
		}
		for declaration in index.declarations_named(ctx.view.index, directory, name, context.temp_allocator) {
			if file := file_at(ctx, declaration.path); file != nil {
				return file, true
			}
		}
		return nil, false
	}}
}

@(private = "file")
branches_of :: proc(ctx: ^Context, file: ^syntax.File) -> []Span {
	if spans, is_known := ctx.reach.branches[file.id]; is_known {
		return spans
	}
	found := make([dynamic]Span)
	if strings.contains(file.text, "when") {
		for statement in syntax.tree(file).decls {
			find_branches_of(statement, &found)
		}
		if len(found) == 0 {
			append(&found, Span{})
		}
	}
	ctx.reach.branches[file.id] = found[:]
	return found[:]
}

@(private = "file")
is_within :: proc(spans: []Span, offset: int) -> bool {
	for span in spans {
		if offset >= span.start && offset < span.end {
			return true
		}
	}
	return false
}

@(private = "file")
find_branches_of :: proc(statement: ^ast.Stmt, spans: ^[dynamic]Span) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.When_Stmt:
		append(spans, Span{node.pos.offset, node.end.offset})
	case ^ast.Foreign_Block_Decl:
		find_branches_of(node.body, spans)
	case ^ast.Block_Stmt:
		for inner in node.stmts {
			find_branches_of(inner, spans)
		}
	}
}
