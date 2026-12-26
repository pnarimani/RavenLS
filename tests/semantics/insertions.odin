package semantics

import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

HALF_TYPED := []string {
	"@.",
	"@.zq",
	"@->",
	"if @.",
	"if @. {\n}",
	"if !@.",
	"if a9 == 1 && @.",
	"if x9 := @.",
	"if x9, y9 := @.",
	"if x9 := 1; @.",
	"for i := 0; i < @.",
	"for q in @.",
	"#unroll for q in @.",
	"#unroll(4, tail = .None) for q in @.",
	"q: proc(y9: type_of(@.))",
	"switch @.",
	"switch x9 := @.",
	"switch x9 in @.",
	"when @.",
	"return @.",
	"defer @.",
	"{ @.",
	"x9 := @.",
	"x9, y9 := @.",
	"x9: int = @.",
	"x9 := &@.",
	"x9 := (@.",
	"x9 := cast(int)@.",
	"x9 := @. or_else 1",
	"x9 := @. ? 1 : 2",
	"x9 := T9{a = @.",
	"x9 := T9{\n\ta = @.\n}",
	"x9 += @.",
	"y9 = 1 + @.",
	"@. = 3",
	"f9(@.",
	"f9(1, @.)",
	"fmt.println(\"a\", @.",
	"a9[@.",
	"a9[@.]",
}

Survival :: struct {
	asked, lost, next_lost:  int,
	examples, next_examples: [dynamic]string,
}

@(private = "file")
Receiver :: struct {
	statement, start: int,
	text:             string,
}

@(private = "file")
Search :: struct {
	file:      ^syntax.File,
	statement: int,
	found:     ^[dynamic]Receiver,
}

insert_half_typed_code :: proc(resolver: ^testkit.Resolver, path: string, sample_count: int) -> (survivals: []Survival) {
	survivals = make([]Survival, len(HALF_TYPED))
	file := snapshot.hold_file(&resolver.files, path)
	code := strings.clone(file.text)
	receivers := find_receivers(file)
	known := 0
	for i := 0; known < sample_count && i < len(receivers); i += 1 {
		receiver := receivers[(i * 7919) % len(receivers)]
		line_start := strings.last_index_byte(code[:receiver.statement], '\n') + 1
		indentation := code[line_start:receiver.statement]
		if strings.trim_space(indentation) != "" {
			continue
		}
		truth := types_in_version(resolver, path, code, {receiver.start, receiver.start}, len(receiver.text))[0]
		if truth == "unknown" {
			continue
		}
		known += 1
		for template, t in HALF_TYPED {
			position := receiver.statement + strings.index(template, "@")
			line, _ := strings.replace_all(template, "@", receiver.text)
			defer delete(line)
			inserted := strings.concatenate({code[:receiver.statement], line, "\n", indentation, code[receiver.statement:]})
			defer delete(inserted)
			moved := receiver.start + len(line) + 1 + len(indentation)
			found := types_in_version(resolver, path, inserted, {position, moved}, len(receiver.text))
			survivals[t].asked += 1
			number := strings.count(code[:receiver.statement], "\n") + 1
			if found[0] != truth {
				survivals[t].lost += 1
				append(&survivals[t].examples, fmt.aprintf("%s:%d `%s`: %s instead of %s", path, number, line, found[0], truth))
			}
			if found[1] != truth {
				survivals[t].next_lost += 1
				append(&survivals[t].next_examples, fmt.aprintf("%s:%d after `%s`: %s instead of %s", path, number, line, found[1], truth))
			}
		}
	}
	return
}

@(private = "file")
types_in_version :: proc(resolver: ^testkit.Resolver, path, code: string, starts: [2]int, length: int) -> (types: [2]string) {
	original := resolver.view
	testkit.end_resolving(resolver)
	file := syntax.create(&resolver.documents, path, 1, code)
	resolver.view = snapshot.create({settings = original.settings, listings = original.listings, sources = original.sources, open_files = {file}})
	testkit.begin_resolving(resolver)
	for start, i in starts {
		type := sema.type_between(&resolver.session, file, start, start + length)
		types[i] = strings.clone(sema.text_of_type(&resolver.session, type))
	}
	testkit.end_resolving(resolver)
	syntax.release(file)
	snapshot.release(resolver.view)
	resolver.view = original
	testkit.begin_resolving(resolver)
	return
}

@(private = "file")
find_receivers :: proc(file: ^syntax.File) -> []Receiver {
	found := make([dynamic]Receiver)
	search := Search{file, -1, &found}
	visitor := ast.Visitor {
		data  = &search,
		visit = visit_block,
	}
	for declaration in syntax.tree(file).decls {
		syntax.walk_with_bodies(&visitor, file, declaration, syntax.PARSE_AGAIN)
	}
	return found[:]
}

@(private = "file")
visit_block :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	search := (^Search)(visitor.data)
	#partial switch block in node.derived {
	case ^ast.Import_Decl, ^ast.Attribute, ^ast.Proc_Type:
		return nil
	case ^ast.Block_Stmt:
		for statement in block.stmts {
			#partial switch _ in statement.derived {
			case ^ast.Expr_Stmt, ^ast.Assign_Stmt, ^ast.Return_Stmt, ^ast.If_Stmt, ^ast.Value_Decl:
				inner := Search{search.file, statement.pos.offset, search.found}
				selectors := ast.Visitor {
					data  = &inner,
					visit = visit_statement,
				}
				ast.walk(&selectors, statement)
			}
		}
	}
	return visitor
}

@(private = "file")
visit_statement :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	search := (^Search)(visitor.data)
	#partial switch selector in node.derived {
	case ^ast.Block_Stmt, ^ast.Proc_Lit:
		return nil
	case ^ast.Selector_Expr:
		text := search.file.text[selector.expr.pos.offset:selector.expr.end.offset]
		if len(text) < 40 && !strings.contains(text, "\n") {
			append(search.found, Receiver{search.statement, selector.expr.pos.offset, strings.clone(text)})
		}
	}
	return visitor
}
