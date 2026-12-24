package variables

import "../../refactor"
import "../../sema"
import "../../syntax"
import "base:runtime"
import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:reflect"
import "core:slice"

@(private = "file")
Search :: struct {
	x:       ^Extraction,
	kind:    typeid,
	code:    string,
	names:   []refactor.Name,
	type:    string,
	stack:   [dynamic]^ast.Node,
	matches: [dynamic]Occurrence,
}

@(private)
occurrences_of :: proc(x: ^Extraction) -> (found: []Occurrence, anchor: refactor.Anchor, reason: refactor.Reason) {
	matches := matching_code(x)
	if len(matches) < 2 {
		return
	}
	if !x.is_constant {
		switch {
		case x.effects.calls != "":
			return nil, {}, fmt.aprintf("'%s' would be called once instead of %d times", x.effects.calls, len(matches))
		case x.effects.leaves != "":
			return nil, {}, fmt.aprintf("'%s' would be checked once instead of %d times", x.effects.leaves, len(matches))
		case x.effects.creates:
			return nil, {}, fmt.aprintf("one value would be created instead of %d", len(matches))
		}
	}
	found = matches
	for {
		anchor, reason = anchor_for(x, found)
		if reason != nil {
			return nil, {}, reason
		}
		reached := unchanged_from(x, anchor, found)
		if len(reached) == len(found) {
			break
		}
		found = reached
		if len(found) < 2 {
			return nil, {}, nil
		}
	}
	if !x.is_constant && x.effects.can_panic && !is_always_reached(anchor, found[0].path) {
		return nil, {}, nil
	}
	start, _ := syntax.extent_of(x.path[x.at])
	for occurrence in found {
		if occurrence.start == start {
			return
		}
	}
	return nil, {}, nil
}

@(private = "file")
anchor_for :: proc(x: ^Extraction, found: []Occurrence) -> (anchor: refactor.Anchor, reason: refactor.Reason) {
	shared := len(found[0].path)
	for occurrence in found[1:] {
		length := min(shared, len(occurrence.path))
		shared = 0
		for shared < length && occurrence.path[shared] == found[0].path[shared] {
			shared += 1
		}
	}
	at := shared
	for at > 0 && refactor.statements_of(found[0].path[at - 1]) == nil {
		at -= 1
	}
	if at >= len(found[0].path) {
		return {}, "there is no place for the declaration"
	}
	anchor = {kind = .Line, statement = found[0].path[at], at = at, is_file_level = x.anchor.is_file_level}
	start, _ := syntax.extent_of(anchor.statement)
	value_start, value_end := x.value.pos.offset, x.value.end.offset
	for &name in refactor.names_within(x.found, value_start, value_end) {
		if name.is_local && !refactor.is_member(&name) && name.target.offset >= start && !(name.target.offset >= value_start && name.target.offset < value_end) {
			return {}, fmt.aprintf("'%s' is not declared where all of them are", x.file.text[name.start:name.end])
		}
	}
	return
}

@(private = "file")
unchanged_from :: proc(x: ^Extraction, anchor: refactor.Anchor, matches: []Occurrence) -> []Occurrence {
	if x.is_constant {
		return matches
	}
	anchor_start, _ := syntax.extent_of(anchor.statement)
	primary, _ := syntax.extent_of(x.path[x.at])
	reached := make([dynamic]Occurrence)
	for match in matches {
		if refactor.changes_before_use(x.found, x.effects, anchor_start - 1, match.path) != "" {
			if match.start < primary {
				clear(&reached)
				continue
			}
			break
		}
		append(&reached, match)
	}
	return reached[:]
}

@(private = "file")
is_always_reached :: proc(anchor: refactor.Anchor, path: []^ast.Node) -> bool {
	for node in path[anchor.at + 1:] {
		#partial switch _ in node.derived {
		case ^ast.Block_Stmt, ^ast.Case_Clause:
			return false
		}
	}
	evaluation := refactor.evaluation_of(path, anchor, len(path) - 1)
	return !evaluation.is_conditional && !evaluation.is_repeated
}

@(private = "file")
matching_code :: proc(x: ^Extraction) -> []Occurrence {
	start, end := x.value.pos.offset, x.value.end.offset
	search := Search {
		x       = x,
		kind    = reflect.union_variant_typeid(x.value.derived),
		code    = x.file.text[start:end],
		names   = refactor.names_within(x.found, start, end),
		type    = sema.text_of_type(x.session, sema.type_of_expression(x.session, x.file, x.value)),
		stack   = make([dynamic]^ast.Node),
		matches = make([dynamic]Occurrence),
	}
	visitor := ast.Visitor{visit, &search}
	syntax.walk_with_bodies(&visitor, x.file, x.found.declaration, sema.bodies_in(x.session, x.file))
	return search.matches[:]
}

@(private = "file")
visit :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	search := (^Search)(visitor.data)
	if node == nil {
		pop(&search.stack)
		return nil
	}
	append(&search.stack, node)
	if reflect.union_variant_typeid(node.derived) == search.kind && is_match(search, cast(^ast.Expr)node) {
		x := search.x
		path := make([dynamic]^ast.Node, 0, len(search.stack))
		append(&path, ..search.stack[:])
		for len(path) > 1 {
			if _, is_paren := path[len(path) - 2].derived.(^ast.Paren_Expr); !is_paren {
				break
			}
			pop(&path)
		}
		candidate := Extraction{session = x.session, found = x.found, file = x.file, path = path[:], at = len(path) - 1, value = cast(^ast.Expr)node}
		if is_value_place(candidate.path) && use_of_value(&candidate) == nil {
			start, end := syntax.extent_of(candidate.path[candidate.at])
			append(&search.matches, Occurrence{start, end, candidate.path})
			pop(&search.stack)
			return nil
		}
	}
	return visitor
}

@(private = "file")
is_match :: proc(search: ^Search, node: ^ast.Expr) -> bool {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	x := search.x
	start, end := node.pos.offset, node.end.offset
	if !is_same_code(search.code, x.file.text[start:end]) {
		return false
	}
	names := refactor.names_within(x.found, start, end)
	if len(names) != len(search.names) {
		return false
	}
	for &name, i in names {
		other := &search.names[i]
		if refactor.is_member(&name) {
			continue
		}
		if name.has_target != other.has_target || name.target != other.target {
			return false
		}
	}
	return sema.text_of_type(x.session, sema.type_of_expression(x.session, x.file, node), context.temp_allocator) == search.type
}

@(private = "file")
is_same_code :: proc(first, second: string) -> bool {
	a, b: tokenizer.Tokenizer
	ignore :: proc(position: tokenizer.Pos, message: string, arguments: ..any) {}
	tokenizer.init(&a, first, "", ignore)
	tokenizer.init(&b, second, "", ignore)
	for {
		left, right := next_token(&a), next_token(&b)
		if left.kind != right.kind || left.text != right.text {
			return false
		}
		if left.kind == .EOF {
			return true
		}
	}
}

@(private = "file")
next_token :: proc(scanner: ^tokenizer.Tokenizer) -> tokenizer.Token {
	skipped := []tokenizer.Token_Kind{.Comment, .Semicolon}
	for {
		token := tokenizer.scan(scanner)
		if !slice.contains(skipped, token.kind) {
			return token
		}
	}
}
