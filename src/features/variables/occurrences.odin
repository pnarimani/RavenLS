package variables

import "../../refactor"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"

@(private)
occurrences_of :: proc(x: ^Extraction) -> (found: []Occurrence, anchor: refactor.Anchor, reason: refactor.Reason) {
	paths := refactor.equal_values(x.found, x.value)
	if !x.is_constant {
		kept := 0
		for path in paths {
			if !needs_constant(x, path) && enclosing_procedure(path) == enclosing_procedure(x.path) {
				paths[kept] = path
				kept += 1
			}
		}
		paths = paths[:kept]
	}
	if len(paths) < 2 {
		return
	}
	if !x.is_constant {
		switch {
		case x.effects.calls != "":
			return nil, {}, fmt.aprintf("'%s' would be called once instead of %d times", x.effects.calls, len(paths))
		case x.effects.leaves != "":
			return nil, {}, fmt.aprintf("'%s' would be checked once instead of %d times", x.effects.leaves, len(paths))
		case x.effects.creates:
			return nil, {}, fmt.aprintf("one value would be created instead of %d", len(paths))
		}
	}
	matches := make([]Occurrence, len(paths))
	for path, i in paths {
		start, end := syntax.extent_of(path[len(path) - 1])
		matches[i] = {start, end, path}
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
is_statement_of :: proc(holder, node: ^ast.Node) -> bool {
	if _, is_case := node.derived.(^ast.Case_Clause); is_case {
		return false
	}
	for statement in refactor.statements_of(holder) {
		if cast(^ast.Node)statement == node {
			return true
		}
	}
	return false
}

@(private = "file")
enclosing_procedure :: proc(path: []^ast.Node) -> ^ast.Node {
	#reverse for node in path {
		if _, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure {
			return node
		}
	}
	return nil
}

@(private = "file")
needs_constant :: proc(x: ^Extraction, path: []^ast.Node) -> bool {
	at := len(path) - 1
	anchor, _ := refactor.anchor_of(path, at)
	evaluation := refactor.evaluation_of(path, anchor, at)
	if evaluation.needs_constant || evaluation.is_case_value {
		return true
	}
	return refactor.is_constant(x.found, path[at]) && refactor.folds_when_constant(x.session, x.file, path)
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
	for at > 0 && (at >= len(found[0].path) || !is_statement_of(found[0].path[at - 1], found[0].path[at])) {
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
	return !evaluation.is_conditional && evaluation.repeated == nil
}
