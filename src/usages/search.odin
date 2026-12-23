package usages

import "../index"
import "../request"
import "../sema"
import "../snapshot"
import "../syntax"
import "base:runtime"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

Search :: struct {
	ctx:         ^request.Context,
	is_complete: bool,
	worlds:      [dynamic]^World,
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
		is_complete = true,
		worlds      = make([dynamic]^World),
	}
}

end :: proc(search: ^Search) {
	for world in search.worlds {
		destroy_world(world)
	}
	clear(&search.worlds)
}

visit :: proc(search: ^Search, subject: ^Subject, data: ^$T, each: proc(usage: ^Usage, data: ^T)) -> (completed: bool) {
	return visit_usages(search, subject, {data, (proc(usage: ^Usage, data: rawptr))(rawptr(each))})
}

@(private)
Visitor :: struct {
	data: rawptr,
	each: proc(usage: ^Usage, data: rawptr),
}

@(private = "file")
visit_usages :: proc(search: ^Search, subject: ^Subject, visitor: Visitor) -> (completed: bool) {
	if subject.is_package {
		return visit_package(search, subject, visitor)
	}
	words := make([dynamic]string)
	append(&words, subject.name)
	append(&words, ..subject.other_names)
	for i := 0; i < len(words); i += 1 {
		for path in candidates(search, subject, words[i]) {
			if request.is_cancelled(search.ctx) {
				return false
			}
			visit_file(search, subject, words[i], path, &words, visitor)
			trim_worlds(search)
		}
	}
	return visit_declarations_elsewhere(search, subject, visitor)
}

@(private = "file")
visit_file :: proc(search: ^Search, subject: ^Subject, word, path: string, words: ^[dynamic]string, visitor: Visitor) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	file := request.file_at(search.ctx, path)
	if file == nil {
		return
	}
	session := session_for(search, file)
	for found in sema.occurrences_of(session, file, word, context.temp_allocator) {
		occurrence, resolver := found, session
		if occurrence.symbol == nil && is_conditional(occurrence.path) && session == &search.ctx.resolver {
			resolver = resolve_in_other_worlds(search, file, &occurrence)
			if resolver == nil {
				continue
			}
		}
		if is_subject(resolver, occurrence.symbol, subject) || is_subject(resolver, occurrence.written, subject) {
			report(occurrence, file, resolver, visitor)
		}
		if carrier := carrier_of(&occurrence); carrier != "" && can_be_grouped(subject.kind) && !slice.contains(words[:], carrier) {
			append(words, strings.clone(carrier))
		}
	}
}

@(private)
report :: proc(occurrence: sema.Occurrence, file: ^syntax.File, session: ^sema.Session, visitor: Visitor, is_import_a_usage := false) {
	usage := Usage {
		occurrence = occurrence,
		file       = file,
		session    = session,
	}
	classify(&usage)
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
					return ident.name if is_ident else ""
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
		file := request.file_at(search.ctx, target.path)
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

@(private)
candidates :: proc(search: ^Search, subject: ^Subject, word: string) -> []string {
	paths := make([dynamic]string)
	if subject.reach == .File {
		append(&paths, subject.path)
		return paths[:]
	}
	found, is_complete := snapshot.files_mentioning(search.ctx.view, word, context.temp_allocator)
	search.is_complete &&= is_complete
	append_matching(&paths, found, subject, search.ctx.file.path, true)
	append_matching(&paths, found, subject, search.ctx.file.path, false)
	return paths[:]
}

@(private = "file")
append_matching :: proc(paths: ^[dynamic]string, found: []index.Indexed_File, subject: ^Subject, first: string, is_near: bool) {
	for file in found {
		is_in_package := os.dir(file.path) == subject.directory
		if subject.reach == .Package && !is_in_package {
			continue
		}
		if is_near == (is_in_package || file.path == first) {
			append(paths, file.path)
		}
	}
}
