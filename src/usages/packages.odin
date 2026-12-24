package usages

import "../request"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "base:runtime"
import "core:odin/ast"
import "core:os"
import "core:strings"

package_clause :: proc(file: ^syntax.File) -> (start, end: int, ok: bool) {
	tree := syntax.tree(file)
	if tree.pkg_name == "" || tree.pkg_token.pos.offset >= len(file.text) {
		return
	}
	found := strings.index(file.text[tree.pkg_token.pos.offset + len("package"):], tree.pkg_name)
	if found < 0 {
		return
	}
	start = tree.pkg_token.pos.offset + len("package") + found
	return start, start + len(tree.pkg_name), true
}

@(private)
package_subject :: proc(search: ^Search, file: ^syntax.File) -> Subject {
	directory := os.dir(file.path)
	return {
		name            = strings.clone(syntax.tree(file).pkg_name),
		kind            = .Import,
		path            = strings.clone(file.path),
		directory       = strings.clone(directory),
		reach           = .Workspace,
		is_package      = true,
		is_in_workspace = !workspace.is_library(search.view.settings, directory),
	}
}

@(private)
visit_package :: proc(search: ^Search, subject: ^Subject, visitor: Visitor) -> (completed: bool) {
	for path in candidates(search, subject, subject.name) {
		if request.is_cancelled(search.ctx) {
			return false
		}
		if os.dir(path) != subject.directory {
			continue
		}
		file := file_at(search, path)
		if file == nil {
			continue
		}
		if start, end, has_clause := package_clause(file); has_clause && file.text[start:end] == subject.name {
			usage := Usage {
				occurrence = {start = start, end = end},
				file       = file,
				session    = session_for(search, file),
				role       = .Package_Clause,
				argument   = NOT_AN_ARGUMENT,
			}
			visitor.each(&usage, visitor.data)
		}
		trim(search, file)
	}
	found, is_complete := snapshot.files_mentioning(search.view, longest_word(os.base(subject.directory)))
	search.is_complete &&= is_complete
	for candidate in found {
		if request.is_cancelled(search.ctx) {
			return false
		}
		visit_importing_file(search, subject, candidate.path, visitor)
		trim(search, file_at(search, candidate.path))
	}
	return !request.is_cancelled(search.ctx)
}

@(private)
visit_importing_file :: proc(search: ^Search, subject: ^Subject, path: string, visitor: Visitor) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	file := file_at(search, path)
	if file == nil {
		return
	}
	names := make([dynamic]string, context.temp_allocator)
	for imported in imports_of(search, file) {
		if imported.directory == subject.directory {
			append(&names, sema.name_of_import(imported.node))
		}
	}
	session := session_for(search, file)
	for name in names {
		for occurrence in sema.occurrences_of(session, file, name, context.temp_allocator) {
			if occurrence.symbol != nil && sema.imported_directory(occurrence.symbol) == subject.directory {
				report(occurrence, file, session, visitor, is_import_a_usage = true)
			}
		}
	}
}

@(private)
Import :: struct {
	node:      ^ast.Import_Decl,
	directory: string,
}

@(private)
imports_of :: proc(search: ^Search, file: ^syntax.File) -> []Import {
	imports := make([dynamic]Import, context.temp_allocator)
	for declaration in syntax.tree(file).decls {
		collect_imports(search, file, declaration, &imports)
	}
	return imports[:]
}

@(private = "file")
collect_imports :: proc(search: ^Search, file: ^syntax.File, statement: ^ast.Stmt, imports: ^[dynamic]Import) {
	if statement == nil {
		return
	}
	#partial switch node in statement.derived {
	case ^ast.Import_Decl:
		path := strings.trim(node.relpath.text, "\"`")
		if directory, is_resolved := workspace.resolve_import(search.view.settings, os.dir(file.path), path, context.temp_allocator); is_resolved {
			append(imports, Import{node, directory})
		}
	case ^ast.When_Stmt:
		collect_imports(search, file, node.body, imports)
		collect_imports(search, file, node.else_stmt, imports)
	case ^ast.Block_Stmt:
		for inner in node.stmts {
			collect_imports(search, file, inner, imports)
		}
	}
}

@(private)
longest_word :: proc(text: string) -> string {
	longest: string
	rest := text
	for word in strings.fields_proc(rest, proc(character: rune) -> bool {
		return !(character == '_' || character >= '0' && character <= '9' || character >= 'a' && character <= 'z' || character >= 'A' && character <= 'Z' || character >= 0x80)
	}, context.temp_allocator) {
		if len(word) > len(longest) {
			longest = word
		}
	}
	return longest
}
