package using_actions

import "../../request"
import "../../sema"
import "../../snapshot"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
Meaning :: struct {
	name:   string,
	start:  int,
	path:   string,
	offset: int,
	kind:   sema.Symbol_Kind,
}

@(private)
check_result :: proc(ctx: ^request.Context, target: Using, changes: []Change, names: []sema.Written_Name) -> (problem: string) {
	before := meanings_of(&ctx.resolver, names)
	index, _ := slice.linear_search(syntax.tree(ctx.file).decls[:], cast(^ast.Stmt)target.declaration)
	sema.end(&ctx.resolver)

	edited := syntax.create(ctx.view.sources.pool, ctx.file.path, ctx.file.version, text_after(ctx.file.text, changes), ctx.file.uri)
	defer syntax.release(edited)
	view := new_clone(ctx.view^)
	snapshot.use_open_files(view, with_file(ctx.view.open_files, edited))
	files := new_clone(snapshot.begin_files(view))
	defer snapshot.end_files(files)
	session := new_clone(sema.begin(files, ctx.resolver.cache, &ctx.cancellation))
	defer sema.end(session)

	declarations := syntax.tree(edited).decls
	if len(syntax.errors(edited)) > len(syntax.errors(ctx.file)) || len(declarations) != len(syntax.tree(ctx.file).decls) {
		return "the result would have a syntax error"
	}
	found, is_known := sema.names_of_declaration(session, edited, declarations[index])
	if !is_known {
		return "the names could not be resolved"
	}
	after := make(map[int]Meaning)
	for meaning in meanings_of(session, found) {
		after[meaning.start] = meaning
	}
	for meaning in before {
		if is_removed(changes, meaning.start) {
			continue
		}
		if !is_same(after, expected_at(ctx, changes, meaning, moved(changes, meaning.start))) {
			return fmt.aprintf("'%s' would mean something else", meaning.name)
		}
	}
	for change in changes {
		length := len(change.text) - 1
		if length <= 0 {
			continue
		}
		start := moved(changes, change.start) - len(change.text)
		for meaning in before {
			if change.copied <= meaning.start && meaning.start < change.copied + length && !is_same(after, expected_at(ctx, changes, meaning, start + meaning.start - change.copied)) {
				return fmt.aprintf("'%s' would mean something else", meaning.name)
			}
		}
	}
	return ""
}

@(private = "file")
meanings_of :: proc(session: ^sema.Session, names: []sema.Written_Name) -> []Meaning {
	paths := make(map[string]string, context.temp_allocator)
	meanings := make([]Meaning, len(names))
	for name, i in names {
		meanings[i] = {name = strings.clone(name.name.name), start = name.name.pos.offset}
		if name.symbol == nil {
			continue
		}
		meanings[i].kind = name.symbol.kind
		if site, is_declared := sema.declaration_of(session, name.symbol); is_declared {
			if site.file.path not_in paths {
				path := strings.clone(site.file.path)
				paths[path] = path
			}
			meanings[i].path = paths[site.file.path]
			meanings[i].offset = site.start
		}
	}
	return meanings
}

@(private = "file")
expected_at :: proc(ctx: ^request.Context, changes: []Change, before: Meaning, start: int) -> (expected: Meaning) {
	expected = before
	expected.start = start
	if before.path == ctx.file.path {
		expected.offset = moved(changes, before.offset)
	}
	return
}

@(private = "file")
is_same :: proc(meanings: map[int]Meaning, expected: Meaning) -> bool {
	return meanings[expected.start] == expected
}

@(private = "file")
is_removed :: proc(changes: []Change, offset: int) -> bool {
	next := first_ending_after(changes, offset)
	return next < len(changes) && changes[next].start <= offset
}

@(private = "file")
moved :: proc(changes: []Change, offset: int) -> int {
	next := first_ending_after(changes, offset)
	return offset + (changes[next - 1].shift if next > 0 else 0)
}

@(private = "file")
first_ending_after :: proc(changes: []Change, offset: int) -> int {
	low, high := 0, len(changes)
	for low < high {
		middle := (low + high) / 2
		if changes[middle].end <= offset {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low
}

@(private = "file")
text_after :: proc(code: string, changes: []Change) -> string {
	b := strings.builder_make(0, len(code) + 256)
	end := 0
	for change in changes {
		strings.write_string(&b, code[end:change.start])
		strings.write_string(&b, change.text)
		end = change.end
	}
	strings.write_string(&b, code[end:])
	return strings.to_string(b)
}

@(private = "file")
with_file :: proc(open_files: []^syntax.File, edited: ^syntax.File) -> []^syntax.File {
	files := make([dynamic]^syntax.File)
	for file in open_files {
		if file.path != edited.path {
			append(&files, file)
		}
	}
	append(&files, edited)
	return files[:]
}
