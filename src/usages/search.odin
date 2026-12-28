package usages

import "../arenas"
import "../index"
import "../request"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "base:runtime"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

Search :: struct {
	ctx:         ^request.Context,
	view:        ^snapshot.View,
	files:       ^snapshot.Request_Files,
	resolver:    ^sema.Session,
	is_complete: bool,
	near:        string,
	uses_one_target: bool,
	edited:      ^World,
	pool:        ^arenas.Pool,
	texts:       ^workspace.Sources,
	unresolved:  [dynamic]Unresolved,
	worlds:      [dynamic]^World,
	load:        Load,
	scopes:      [dynamic]^Scope,
	seeks_doubts: bool,
	surveys:      [Outside_Code]Maybe([]workspace.Surveyed_Package),
}

Outside_Code :: enum {
	Excluded,
	Collections,
}

Usage :: struct {
	using occurrence: sema.Occurrence,
	file:             ^syntax.File,
	session:          ^sema.Session,
	role:             Role,
	is_partial:       bool,
	call:             ^ast.Call_Expr,
	argument:         int,
}

begin :: proc(search: ^Search, ctx: ^request.Context) {
	search^ = {
		ctx         = ctx,
		view        = ctx.view,
		files       = &ctx.files,
		resolver    = &ctx.resolver,
		is_complete = true,
		near        = strings.clone(ctx.file.path) if ctx.file != nil else "",
		worlds      = make([dynamic]^World),
		unresolved  = make([dynamic]Unresolved),
		scopes      = make([dynamic]^Scope),
	}
}

EDITED_BUDGET :: 8 << 20

Edited_Texts :: struct {
	is_edited: proc(data: rawptr, path: string) -> bool,
	create:    proc(data: rawptr, pool: ^arenas.Pool, path: string) -> ^syntax.File,
	data:      rawptr,
}

begin_edited :: proc(search: ^Search, ctx: ^request.Context, texts: Edited_Texts) {
	view := ctx.view^
	open_files := make([dynamic]^syntax.File)
	for file in ctx.view.open_files {
		if !texts.is_edited(texts.data, file.path) {
			append(&open_files, file)
		}
	}
	begin(search, ctx)
	search.pool = new(arenas.Pool)
	arenas.init(search.pool, syntax.ARENA_LIMITS, runtime.heap_allocator())
	search.texts = new(workspace.Sources)
	workspace.init_sources(search.texts, search.pool, EDITED_BUDGET, runtime.heap_allocator())
	search.texts.edits = {ctx.view.sources, texts.data, texts.create}
	snapshot.use_open_files(&view, open_files[:])
	view.sources = search.texts
	search.edited = create_world(&view, ctx.view.settings.configuration_index, ctx)
	search.view = &search.edited.view
	search.files = &search.edited.files
	search.resolver = &search.edited.session
}

file_at :: proc(search: ^Search, path: string) -> ^syntax.File {
	return snapshot.hold_file(search.files, path)
}

end :: proc(search: ^Search) {
	for world in search.worlds {
		destroy_world(world)
	}
	clear(&search.worlds)
	if search.edited != nil {
		destroy_world(search.edited)
	}
	if search.texts != nil {
		workspace.destroy_sources(search.texts)
	}
	if search.pool != nil {
		arenas.destroy(search.pool)
	}
}

visit :: proc(search: ^Search, subject: ^Subject, data: ^$T, each: proc(usage: ^Usage, data: ^T)) -> (completed: bool) {
	return visit_usages(search, subject, {data, (proc(usage: ^Usage, data: rawptr))(rawptr(each))})
}

@(private)
Word :: struct {
	name, home: string,
}

@(private = "file")
Visit :: struct {
	name, path: string,
}

@(private)
Visitor :: struct {
	data: rawptr,
	each: proc(usage: ^Usage, data: rawptr),
}

usage_of :: proc(session: ^sema.Session, file: ^syntax.File, occurrence: sema.Occurrence) -> (usage: Usage) {
	usage = {occurrence = occurrence, file = file, session = session}
	classify(&usage)
	return
}

visit_in_file :: proc(search: ^Search, subject: ^Subject, file: ^syntax.File, data: ^$T, each: proc(usage: ^Usage, data: ^T)) {
	words := make([dynamic]Word)
	append(&words, Word{subject.name, subject.directory})
	visit_file(search, subject, subject.name, file.path, &words, {data, (proc(usage: ^Usage, data: rawptr))(rawptr(each))})
}

@(private = "file")
visit_usages :: proc(search: ^Search, subject: ^Subject, visitor: Visitor) -> (completed: bool) {
	if subject.is_package {
		return visit_package(search, subject, visitor)
	}
	words := make([dynamic]Word)
	append(&words, Word{subject.name, subject.directory})
	for name in subject.other_names {
		append(&words, Word{name, subject.directory})
	}
	visited := make(map[Visit]bool)
	for i := 0; i < len(words); i += 1 {
		word := words[i]
		for path in candidates(search, subject, word.name, word.home) {
			if request.is_cancelled(search.ctx) {
				return false
			}
			if (Visit{word.name, path}) in visited {
				continue
			}
			visited[{word.name, path}] = true
			visit_file(search, subject, word.name, path, &words, visitor)
			trim(search, file_at(search, path))
		}
	}
	return visit_declarations_elsewhere(search, subject, visitor)
}

@(private)
visit_file :: proc(search: ^Search, subject: ^Subject, word, path: string, words: ^[dynamic]Word, visitor: Visitor) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	file := file_at(search, path)
	if file == nil {
		return
	}
	session := session_for(search, file)
	doubts: Doubts
	defer settle_doubts(search, session, file, &doubts)
	for found in sema.occurrences_at(session, file, places_to_check(subject, file, word), context.temp_allocator) {
		occurrence, resolver := found, session
		if occurrence.symbol == nil && !search.uses_one_target && is_conditional(occurrence.path) && session == search.resolver {
			resolver = resolve_in_other_worlds(search, file, &occurrence)
			if resolver == nil {
				resolver = session
			}
		}
		if occurrence.symbol == nil && !search.uses_one_target {
			note_unknown(&doubts, file, subject, &occurrence)
		}
		is_ours := is_subject(resolver, occurrence.symbol, subject) || is_subject(resolver, occurrence.written, subject)
		if is_ours {
			report(occurrence, file, resolver, visitor)
		}
		if !can_be_grouped(subject.kind) || !can_carry(occurrence.symbol, is_ours) {
			continue
		}
		if carrier := carrier_of(&occurrence); carrier != "" {
			if !slice.contains(words[:], Word{carrier, os.dir(path)}) {
				append(words, Word{strings.clone(carrier), strings.clone(os.dir(path))})
			}
		}
	}
}

@(private)
report :: proc(occurrence: sema.Occurrence, file: ^syntax.File, session: ^sema.Session, visitor: Visitor, is_import_a_usage := false) {
	usage := usage_of(session, file, occurrence)
	if usage.role == .Declaration && is_import_a_usage {
		usage.role = .Import
	}
	visitor.each(&usage, visitor.data)
}

@(private = "file")
can_be_grouped :: proc(kind: sema.Symbol_Kind) -> bool {
	return kind == .Procedure || kind == .Asm
}

@(private = "file")
can_carry :: proc(symbol: ^sema.Symbol, is_ours: bool) -> bool {
	return is_ours || symbol == nil || symbol.kind == .Group
}

@(private)
is_conditional :: proc(path: []^ast.Node) -> bool {
	for node in path {
		if _, is_when := node.derived.(^ast.When_Stmt); is_when {
			return true
		}
	}
	return false
}

@(private = "file")
carrier_of :: proc(occurrence: ^sema.Occurrence) -> string {
	node := occurrence.path[len(occurrence.path) - 1]
	#reverse for parent in occurrence.path[:len(occurrence.path) - 1] {
		#partial switch holder in parent.derived {
		case ^ast.Selector_Expr:
			if holder.field != node {
				return ""
			}
		case ^ast.Proc_Group, ^ast.Paren_Expr:
		case ^ast.Value_Decl:
			for value, i in holder.values {
				if value == node && !holder.is_mutable && i < len(holder.names) {
					ident, is_ident := holder.names[i].derived.(^ast.Ident)
					return ident.name if is_ident && ident.name != "_" else ""
				}
			}
			return ""
		case:
			return ""
		}
		node = parent
	}
	return ""
}

@(private = "file")
visit_declarations_elsewhere :: proc(search: ^Search, subject: ^Subject, visitor: Visitor) -> (completed: bool) {
	if subject.is_in_workspace {
		return !request.is_cancelled(search.ctx)
	}
	for target in subject.declarations {
		file := file_at(search, target.path)
		if file == nil {
			continue
		}
		session := session_for(search, file)
		if occurrence, is_found := sema.occurrence_at(session, file, target.offset, context.temp_allocator); is_found {
			report(occurrence, file, session, visitor)
		}
	}
	return !request.is_cancelled(search.ctx)
}

syntax_errors :: proc(search: ^Search, file: ^syntax.File) -> []syntax.Error {
	if !file.skips_bodies {
		return syntax.errors(file)
	}
	if search.pool == nil {
		search.pool = new(arenas.Pool)
		arenas.init(search.pool, syntax.ARENA_LIMITS, runtime.heap_allocator())
	}
	whole := syntax.create(search.pool, file.path, 0, file.text)
	defer syntax.release(whole)
	errors := syntax.errors(whole)
	copied := make([]syntax.Error, len(errors))
	for error, i in errors {
		copied[i] = {error.offset, strings.clone(error.message)}
	}
	return copied
}

candidates :: proc(search: ^Search, subject: ^Subject, word: string, home := "") -> []string {
	paths := make([dynamic]string)
	if subject.reach == .File {
		append(&paths, subject.path)
		return paths[:]
	}
	found, is_complete := snapshot.files_mentioning(search.view, word, context.temp_allocator)
	search.is_complete &&= is_complete
	first := search.near if search.near != "" else subject.path
	scope := scope_of(search, subject, home if home != "" else subject.directory)
	append_matching(&paths, found, subject, scope, first, true)
	append_matching(&paths, found, subject, scope, first, false)
	return paths[:]
}

@(private = "file")
append_matching :: proc(paths: ^[dynamic]string, found: []index.Indexed_File, subject: ^Subject, scope: ^Scope, first: string, is_near: bool) {
	for file in found {
		is_in_package := os.dir(file.path) == subject.directory
		if subject.reach == .Package && !is_in_package || !can_see(scope, file) {
			continue
		}
		if is_near == (is_in_package || file.path == first) {
			append(paths, file.path)
		}
	}
}
