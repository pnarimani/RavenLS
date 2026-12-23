package semantics

import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "core:fmt"
import "core:math/rand"
import "core:strings"

EDITED_PROJECT :: `
=== main.odin
package game

import "core:strings"
import "pool"
import "shapes"

Entity :: struct {
	using shape: shapes.Shape,
	name:        string,
	speed:       [3]f32,
	parts:       pool.Pool(Part, LIMIT),
}
Part :: struct { mass: f32, owner: ^Entity }
Event :: union { Part, ^Entity, shapes.Kind }
LIMIT :: shapes.SIDES * 2

update :: proc(entities: []Entity, event: Event) -> (moved: int, ok: bool) {
	for &entity, i in entities {
		entity.speed.xy *= f32(i)
		part := pool.take(&entity.parts) or_continue
		part.mass = shapes.area(entity.shape)
		switch value in event {
		case Part: moved += int(value.mass)
		case ^Entity: value.name = strings.to_upper(entity.name)
		case shapes.Kind: if value == .Round { return moved, true }
		}
	}
	return moved, len(entities) > 0
}

main :: proc() {
	columns: #soa[dynamic]Part
	first := &columns[0]
	first.mass = 1
	count, ok := update({}, first^)
	names := map[string]shapes.Kind{"a" = .Round}
	if kind, found := names["a"]; found { count += int(kind) }
}
=== pool/pool.odin
package pool

import "../shapes"

Pool :: struct($T: typeid, $N: int) {
	items: [N]T,
	used:  bit_set[0 ..< 64],
	kind:  shapes.Kind,
}

take :: proc(pool: ^Pool($T, $N)) -> (item: ^T, ok: bool) {
	for i in 0 ..< N {
		if i not_in pool.used {
			pool.used += {i}
			return &pool.items[i], true
		}
	}
	return nil, false
}

drop :: proc{drop_all, drop_one}
drop_all :: proc(pool: ^$P/Pool) { pool.used = {} }
drop_one :: proc(pool: ^Pool($T, $N), index: int) -> T { return pool.items[index] }
=== shapes/shapes.odin
package shapes

SIDES :: 2 + len(Kind)
Kind :: enum u8 { Round, Square }
Shape :: struct { kind: Kind, size: [2]f32 }

area :: proc(shape: Shape) -> f32 {
	switch shape.kind {
	case .Round: return shape.size.x * 3
	case .Square: return shape.size.x * shape.size.y
	}
	return 0
}
`

@(private = "file")
SNIPPETS := []string {
	" ", "\n", ".", "->", "(", ")", "{", "}", "[", "]", ",", ":", ":=", "::", "^", "&", "$", "#soa", "@(private)", "\"", "`", "/*", "//", "'",
	"using ", "distinct ", "struct {", "union {", "enum {", "proc(", "proc{", "when ", "if ", "for ", "switch ", "case ", "in ", "return ", "defer ",
	"or_else ", "or_return", "..", "..<", "?", "cast(", "type_of(", "size_of(", "map[", "matrix[2, 2]f32", "asm(", "foreign ", "import \"../pool\"\n",
	"Entity", "Part", "Pool", "Shape", "Kind", "LIMIT", "SIDES", "take", "area", "item", "pool.", "shapes.", "int", "f32", "0", "99999999999999999999",
	"Extra :: struct { using next: ^Extra, kind: Kind }\n", "LIMIT :: LIMIT + 1\n", "Kind :: Kind\n", "Self :: struct { self: Self }\n",
}

Edited :: struct {
	edits, names:  int,
	disagreements: [dynamic]string,
}

@(private = "file")
Document :: struct {
	path, original: string,
	code:           string,
}

edit_randomly :: proc(edits: int, seed: u64, compare_every := 10) -> (result: Edited) {
	files, _ := testkit.parse_project(EDITED_PROJECT)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	warm := testkit.open_resolver(directory)
	defer testkit.close_resolver(warm)
	documents := make([]Document, len(files))
	for file, i in files {
		text := file.source.text
		documents[i] = {testkit.path_in(warm.directory, file.path), text, strings.clone(text)}
	}
	state := rand.create(seed)
	context.random_generator = rand.default_random_generator(&state)
	version := 0
	for edit in 1 ..= edits {
		index := rand.int_max(len(documents))
		edited := change(documents[index])
		delete(documents[index].code)
		documents[index].code = edited
		version += 1
		found := answers(warm, documents, version, rand.int_max(4) == 0)
		result.edits += 1
		if edit % compare_every != 0 {
			delete_answers(found)
			continue
		}
		cold := testkit.open_resolver(directory)
		expected := answers(cold, documents, version, false)
		testkit.close_resolver(cold)
		result.names += len(expected)
		compare_answers(&result, documents, edit, seed, found, expected)
		delete_answers(found)
		delete_answers(expected)
	}
	return
}

@(private = "file")
compare_answers :: proc(result: ^Edited, documents: []Document, edit: int, seed: u64, found, expected: []string) {
	if len(found) != len(expected) {
		append(&result.disagreements, fmt.aprintf("seed %d, edit %d: %d names instead of %d", seed, edit, len(found), len(expected)))
		return
	}
	for answer, i in found {
		if answer != expected[i] {
			append(&result.disagreements, fmt.aprintf("seed %d, edit %d: %s instead of %s", seed, edit, answer, expected[i]))
			return
		}
	}
}

@(private = "file")
change :: proc(document: Document) -> string {
	code := document.code
	start := rand.int_max(len(code) + 1)
	switch rand.int_max(8) {
	case 0:
		return strings.clone(document.original)
	case 1, 2:
		end := min(len(code), start + 1 + rand.int_max(30))
		return strings.concatenate({code[:start], code[end:]})
	case 3:
		end := min(len(code), start + rand.int_max(200))
		target := rand.int_max(len(code) + 1)
		return strings.concatenate({code[:target], code[start:end], code[target:]}) if len(code) < 8000 else strings.clone(document.original)
	case 4:
		line_start := strings.last_index_byte(code[:start], '\n') + 1
		length := strings.index_byte(code[line_start:], '\n')
		return strings.concatenate({code[:line_start], code[line_start + length + 1:]})
	}
	return strings.concatenate({code[:start], rand.choice(SNIPPETS), code[start:]})
}

@(private = "file")
answers :: proc(resolver: ^testkit.Resolver, documents: []Document, version: int, is_trimmed: bool) -> []string {
	original := resolver.view
	testkit.end_resolving(resolver)
	open := make([]^syntax.File, len(documents))
	defer delete(open)
	for document, i in documents {
		open[i] = syntax.create(&resolver.documents, document.path, version, document.code)
	}
	resolver.view = snapshot.create({settings = original.settings, listings = original.listings, sources = original.sources, open_files = open})
	testkit.begin_resolving(resolver)
	session := &resolver.session
	described := make([dynamic]string)
	for file in open {
		for name in sema.names_in(session, file, context.temp_allocator) {
			append(&described, describe_answer(session, file, name))
		}
		offset := rand.int_max(len(file.text) + 1)
		sema.visible_names(session, file, offset, context.temp_allocator)
		sema.call_at(session, file, offset)
		sema.expected_type_at(session, file, offset)
		if is_trimmed {
			sema.trim(session)
		}
	}
	testkit.end_resolving(resolver)
	for file in open {
		syntax.release(file)
	}
	snapshot.release(resolver.view)
	resolver.view = original
	testkit.begin_resolving(resolver)
	free_all(context.temp_allocator)
	return described[:]
}

@(private = "file")
describe_answer :: proc(session: ^sema.Session, file: ^syntax.File, name: sema.Name) -> string {
	where_from := "nowhere"
	if site, is_declared := sema.declaration_of(session, name.symbol); is_declared {
		where_from = fmt.tprintf("%s:%d", base_name(site.file.path), site.start)
	}
	type := sema.text_of_type(session, sema.type_of(session, name.symbol), context.temp_allocator) if name.symbol != nil else "unknown"
	return fmt.aprintf("%s:%d %q from %s: %s", base_name(file.path), name.start, file.text[name.start:name.end], where_from, type)
}

@(private = "file")
delete_answers :: proc(described: []string) {
	for answer in described {
		delete(answer)
	}
	delete(described)
}
