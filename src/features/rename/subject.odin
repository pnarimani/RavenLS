package rename

import "../../sema"
import "../../syntax"
import "../../usages"
import "../../workspace"
import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:os"
import "core:strings"

NOTHING_HERE :: "there is no name here that can be renamed"

@(private)
subject_to_rename :: proc(search: ^usages.Search, file: ^syntax.File, offset: int) -> (subject: usages.Subject, start, end: int, reason: string) {
	session := usages.session_for(search, file)
	is_found: bool
	if start, end, is_found = usages.package_clause(file); is_found && start <= offset && offset <= end {
		subject, _ = usages.subject_at(search, file, offset)
		return subject, start, end, reason_against(&subject)
	}
	occurrence: sema.Occurrence
	if occurrence, is_found = sema.occurrence_at(session, file, offset, context.temp_allocator); !is_found {
		return {}, 0, 0, NOTHING_HERE
	}
	start, end = occurrence.start, occurrence.end
	written := file.text[start:end]
	if occurrence.written == nil {
		return {}, 0, 0, fmt.aprintf("the meaning of %q is unknown", written)
	}
	if occurrence.written.file == nil && (occurrence.written.kind == .Builtin || occurrence.written.kind == .Nil) {
		return {}, 0, 0, fmt.aprintf("%q is built into the language", written)
	}
	subject, is_found = usages.subject_of(search, session, occurrence.written)
	if !is_found {
		return {}, 0, 0, fmt.aprintf("%q is built into the language", written)
	}
	if reason = reason_against(&subject); reason != "" {
		return
	}
	if written[0] == '"' || written[0] == '`' {
		if !strings.has_suffix(written[:len(written) - 1], subject.name) {
			return {}, 0, 0, NOTHING_HERE
		}
		end -= 1
		return subject, end - len(subject.name), end, ""
	}
	if written != subject.name {
		reason = fmt.aprintf("%q is another name of %q, which can only be renamed where it is declared", written, subject.name)
	}
	return
}

@(private = "file")
reason_against :: proc(subject: ^usages.Subject) -> string {
	switch {
	case subject.name == "_" || subject.name == "":
		return NOTHING_HERE
	case !subject.is_in_workspace && os.base(subject.directory) == "builtin":
		return fmt.aprintf("%q is built into the language", subject.name)
	case !subject.is_in_workspace:
		return fmt.aprintf("%q is declared in a library, %s", subject.name, subject.path)
	case subject.name == "main" && subject.kind == .Procedure && subject.standing.relation == .Itself:
		return "the program starts in \"main\""
	}
	return ""
}

@(private, rodata)
RESERVED_PACKAGES := []string{"runtime", "builtin", "intrinsics"}

@(private)
problem_with_name :: proc(name: string, subject: ^usages.Subject) -> string {
	if name == "" {
		return "the new name is empty"
	}
	if name == "_" {
		return "\"_\" is not a name, it ignores a value"
	}
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, name, "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	token := tokenizer.scan(&scanner)
	if tokenizer.is_keyword(token.kind) && token.text == name || name == "context" {
		return fmt.aprintf("%q is a keyword", name)
	}
	if token.kind != .Ident || token.text != name || scanner.error_count > 0 {
		return fmt.aprintf("%q is not a valid name", name)
	}
	if subject.is_package {
		for reserved in RESERVED_PACKAGES {
			if name == reserved {
				return fmt.aprintf("%q is a name of the compiler's own packages", name)
			}
		}
	}
	return ""
}

@(private)
place_of :: proc(search: ^usages.Search, file: ^syntax.File, offset: int) -> string {
	line := strings.count(file.text[:offset], "\n") + 1
	path := file.path
	for root in search.view.settings.roots {
		if workspace.is_inside(path, root) {
			path = path[len(root) + 1:]
			break
		}
	}
	return fmt.aprintf("%s:%d", path, line)
}

@(private)
value_declaration_in :: proc(path: []^ast.Node) -> ^ast.Value_Decl {
	#reverse for node in path {
		if declaration, is_value := node.derived.(^ast.Value_Decl); is_value {
			return declaration
		}
	}
	return nil
}
