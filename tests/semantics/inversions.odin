package semantics

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Inversion_Report :: struct {
	places:    int,
	unoffered: int,
	emptied:   int,
	changed:   map[string]int,
	refused:   map[string]int,
	reverted:  int,
	exact:     int,
	compared:  int,
	checks:    int,
	differing: [dynamic]string,
	problems:  [dynamic]string,
	refusals:  [dynamic]string,
}

@(private = "file")
INVERSIONS :: [2]string{"Invert if", "Invert when"}

@(private = "file")
SWAP :: "Invert if and swap the branches"

@(private = "file")
PROBE_FILE :: "ravenls_probe.odin"

@(private = "file")
Place :: struct {
	offset:      int,
	declaration: int,
}

@(private = "file")
Applied :: struct {
	path:      string,
	place:     Place,
	edit:      Span,
	kind:      string,
}

@(private = "file")
Span :: struct {
	start, end: int,
	text:       string,
}

@(private = "file")
Inverter :: struct {
	client:    ^testkit.Client,
	directory: string,
	original:  map[string]string,
	paths:     [dynamic]string,
	targets:   []string,
	works:     [dynamic]string,
	report:    Inversion_Report,
}

invert_and_back :: proc(t: ^testing.T, source: string, stride: int, targets: []string = {"darwin_arm64"}) -> Inversion_Report {
	inverter := Inverter {
		directory = testkit.create_directory(nil),
		targets   = targets,
	}
	defer testkit.remove_directory(inverter.directory)
	copy_package(source, testkit.path_in(inverter.directory, os.base(source)))
	testkit.configure_odin_root(inverter.directory, ODIN_ROOT)
	inverter.client = testkit.start_server_in(t, inverter.directory, testkit.default_options())
	defer testkit.disconnect(inverter.client)

	entries, _ := os.read_all_directory_by_path(testkit.path_in(inverter.directory, os.base(source)), context.allocator)
	for entry in entries {
		if entry.type != .Directory && strings.has_suffix(entry.name, ".odin") {
			append(&inverter.paths, strings.concatenate({os.base(source), "/", entry.name}))
		}
	}
	slice.sort(inverter.paths[:])
	for path in inverter.paths {
		inverter.original[path] = testkit.read_file(inverter.directory, path)
		testkit.open_document(inverter.client, path, inverter.original[path])
	}
	for target in targets {
		if check_with_compiler(testkit.path_in(inverter.directory, os.base(source)), target) == "" {
			append(&inverter.works, target)
		}
	}
	if len(inverter.works) == 0 {
		append(&inverter.report.problems, "the package does not compile before any change")
		return inverter.report
	}

	places := make(map[string][]Place)
	count := 0
	rounds := 0
	for path in inverter.paths {
		found := places_in(inverter.original[path])
		kept := make([dynamic]Place)
		for place in found {
			count += 1
			if count % stride == 0 {
				append(&kept, place)
			}
		}
		places[path] = kept[:]
		per_declaration := make(map[int]int)
		for place in kept {
			per_declaration[place.declaration] += 1
			rounds = max(rounds, per_declaration[place.declaration])
		}
	}

	for round in 0 ..< rounds {
		for title_kind in 0 ..< 2 {
			applied := make([dynamic]Applied)
			for path in inverter.paths {
				seen := make(map[int]int)
				for place in places[path] {
					index := seen[place.declaration]
					seen[place.declaration] += 1
					if index != round {
						continue
					}
					if title_kind == 0 {
						inverter.report.places += 1
					}
					if change, is_offered := request_inversion(&inverter, path, place, title_kind == 1); is_offered {
						append(&applied, change)
					}
				}
			}
			if len(applied) > 0 {
				invert_round(&inverter, os.base(source), applied[:])
			}
		}
	}
	return inverter.report
}

Inverted_Program :: struct {
	code:    string,
	changed: int,
	refused: map[string]int,
}

invert_each :: proc(t: ^testing.T, program: string, wants_swap: bool) -> (result: Inverted_Program) {
	inverter := Inverter {
		directory = testkit.create_directory(nil),
	}
	defer testkit.remove_directory(inverter.directory)
	path := "main.odin"
	testkit.write_file(inverter.directory, path, program)
	testkit.configure_odin_root(inverter.directory, ODIN_ROOT)
	inverter.client = testkit.start_server_in(t, inverter.directory, testkit.default_options())
	defer testkit.disconnect(inverter.client)
	testkit.open_document(inverter.client, path, program)

	result.code = program
	#reverse for _, i in places_in(program) {
		places := places_in(result.code)
		if i >= len(places) {
			continue
		}
		change, is_offered := request_inversion(&inverter, path, places[i], wants_swap, result.code, false, result.code)
		if !is_offered {
			continue
		}
		result.code = with_edits(result.code, path, {change}) or_else result.code
		result.changed += 1
		testkit.change_document(inverter.client, path, result.code)
	}
	for problem in inverter.report.problems {
		testing.expectf(t, false, "%s", problem)
	}
	result.refused = inverter.report.refused
	return
}

@(private = "file")
invert_round :: proc(inverter: ^Inverter, name: string, applied: []Applied) {
	changed := make(map[string]string)
	for path in inverter.paths {
		if result, is_changed := with_edits(inverter.original[path], path, applied); is_changed {
			changed[path] = result
			testkit.change_document(inverter.client, path, result)
			testkit.write_file(inverter.directory, path, result)
		}
	}
	problem := compile_all(inverter, name)
	if problem != "" {
		culprits := 0
		for path, _ in changed {
			testkit.write_file(inverter.directory, path, inverter.original[path])
		}
		for one in applied {
			testkit.write_file(inverter.directory, one.path, with_edits(inverter.original[one.path], one.path, {one}) or_else "")
			if single := compile_all(inverter, name); single != "" {
				culprits += 1
				append(&inverter.report.problems, fmt.aprintf("%s does not compile:\n%s\n--- before\n%s\n--- after\n%s", one.path, single, snippet(inverter.original[one.path], one.place.offset), one.edit.text))
			}
			testkit.write_file(inverter.directory, one.path, inverter.original[one.path])
		}
		if culprits == 0 {
			append(&inverter.report.problems, fmt.aprintf("%s: changes only fail together:\n%s", name, problem))
		}
		for path, result in changed {
			testkit.write_file(inverter.directory, path, result)
		}
	}
	check_partial_orders(inverter, name, applied, changed)

	back := make([dynamic]Applied)
	for one in applied {
		shift := 0
		for other in applied {
			if other.path == one.path && other.edit.start < one.edit.start {
				shift += len(other.edit.text) - (other.edit.end - other.edit.start)
			}
		}
		found := places_in(changed[one.path])
		for place in found {
			if place.offset >= one.edit.start + shift {
				if change, is_offered := request_inversion(inverter, one.path, place, false, changed[one.path], true); is_offered {
					change.kind = one.kind
					append(&back, change)
				}
				break
			}
		}
	}
	restored := make(map[string]string)
	for path, code in changed {
		result := with_edits(code, path, back[:]) or_else code
		restored[path] = result
		testkit.change_document(inverter.client, path, result)
		testkit.write_file(inverter.directory, path, result)
	}
	inverter.report.reverted += len(back)
	is_different := false
	for path, result in restored {
		before := declarations_of(inverter.original[path])
		after := declarations_of(result)
		for one in applied {
			if one.path != path {
				continue
			}
			inverter.report.compared += 1
			index := one.place.declaration
			if index < len(after) && before[index] == after[index] {
				inverter.report.exact += 1
				continue
			}
			is_different = true
			if len(inverter.report.differing) < 200 {
				back := after[index] if index < len(after) else ""
				append(&inverter.report.differing, fmt.aprintf("%s %s\n--- before\n%s\n--- inverted\n%s\n--- back\n%s\n--- end", one.kind, path, before[index], one.edit.text, back))
			}
		}
	}
	if is_different {
		if after := compile_all(inverter, name); after != "" {
			append(&inverter.report.problems, fmt.aprintf("%s does not compile after inverting back:\n%s", name, after))
		}
	}
	for path, _ in changed {
		testkit.change_document(inverter.client, path, inverter.original[path])
		testkit.write_file(inverter.directory, path, inverter.original[path])
	}
}

@(private = "file")
with_edits :: proc(code, path: string, applied: []Applied) -> (result: string, is_changed: bool) {
	edits := make([dynamic]Span)
	for one in applied {
		if one.path == path {
			append(&edits, one.edit)
		}
	}
	if len(edits) == 0 {
		return code, false
	}
	slice.sort_by(edits[:], proc(a, b: Span) -> bool {
		return a.start < b.start
	})
	b := strings.builder_make()
	end := 0
	for edit in edits {
		if edit.start < end {
			continue
		}
		strings.write_string(&b, code[end:edit.start])
		strings.write_string(&b, edit.text)
		end = edit.end
	}
	strings.write_string(&b, code[end:])
	return strings.to_string(b), true
}

@(private = "file")
request_inversion :: proc(inverter: ^Inverter, path: string, place: Place, wants_swap: bool, current := "", is_back := false, instead := "") -> (applied: Applied, ok: bool) {
	client := inverter.client
	code := current if is_back || instead != "" else inverter.original[path]
	lines := text.line_starts(code, context.temp_allocator)
	position := text.range_at(code, lines, place.offset, place.offset, client.encoding)
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, path)},
		range         = position,
	}
	params.ctx.only = {lsp.REFACTOR_REWRITE}
	actions, answered := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	if !answered {
		append(&inverter.report.problems, fmt.aprintf("%s: no answer", path))
		return
	}
	primary: Maybe(lsp.Code_Action)
	swap: Maybe(lsp.Code_Action)
	titles := INVERSIONS
	for action in actions {
		if action.title == SWAP {
			swap = action
		} else if slice.contains(titles[:], action.title) {
			primary = action
		}
	}
	if !wants_swap && !is_back && instead == "" && primary == nil && swap == nil {
		inverter.report.unoffered += 1
	}
	chosen := swap if wants_swap else primary
	action := chosen.? or_return
	if disabled, is_refused := action.disabled.?; is_refused {
		if len(inverter.report.refusals) < 100 {
			append(&inverter.report.refusals, fmt.aprintf("%s %s: %s\n%s", "back" if is_back else "there", path, disabled.reason, snippet(code, place.offset)))
		}
		if is_back {
			inverter.report.refused[fmt.aprintf("back: %s", disabled.reason)] += 1
		} else {
			inverter.report.refused[strings.clone(disabled.reason)] += 1
		}
		return
	}
	edit := action.edit.? or_return
	edits := edit.changes[testkit.uri_in(client, path)]
	if len(edits) != 1 {
		append(&inverter.report.problems, fmt.aprintf("%s: %d edits", path, len(edits)))
		return
	}
	start := text.offset_at(code, lines, edits[0].range.start, client.encoding)
	end := text.offset_at(code, lines, edits[0].range.end, client.encoding)
	applied = {path, place, {start, end, strings.clone(edits[0].new_text)}, ""}
	if result, is_changed := with_edits(code, path, {applied}); is_changed && !is_back && empty_branches(result) > empty_branches(code) {
		inverter.report.emptied += 1
		append(&inverter.report.problems, fmt.aprintf("%s: the result has an empty branch:\n%s\n--- after\n%s", path, snippet(code, place.offset), applied.edit.text))
	}
	if !is_back {
		switch {
		case instead != "":
			applied.kind = "program"
		case wants_swap:
			applied.kind = "swap instead of leaving early"
		case action.title == INVERSIONS[1]:
			applied.kind = "when"
		case swap != nil:
			applied.kind = "early exit"
		case has_else(code, place.offset):
			applied.kind = "swap"
		case strings.contains(applied.edit.text, "} else "):
			applied.kind = "swap or wrap with else"
		case:
			applied.kind = "wrap"
		}
		inverter.report.changed[applied.kind] += 1
	}
	return applied, true
}

@(private = "file")
Found :: struct {
	places:      [dynamic]Place,
	declaration: int,
}

@(private = "file")
parsed :: proc(code: string) -> ^ast.File {
	file := new(ast.File)
	file.src = code
	file.fullpath = "probe.odin"
	state := parser.default_parser()
	state.err = nil
	state.warn = nil
	parser.parse_file(&state, file)
	return file
}

@(private = "file")
places_in :: proc(code: string) -> []Place {
	found: Found
	visitor := ast.Visitor {
		data = &found,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			found := (^Found)(visitor.data)
			#partial switch statement in node.derived {
			case ^ast.If_Stmt:
				append(&found.places, Place{statement.pos.offset, found.declaration})
			case ^ast.When_Stmt:
				append(&found.places, Place{statement.pos.offset, found.declaration})
			}
			return visitor
		},
	}
	for declaration, i in parsed(code).decls {
		found.declaration = i
		ast.walk(&visitor, declaration)
	}
	slice.sort_by(found.places[:], proc(a, b: Place) -> bool {
		return a.offset < b.offset
	})
	return found.places[:]
}

@(private = "file")
empty_branches :: proc(code: string) -> (count: int) {
	visitor := ast.Visitor {
		data = &count,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			body, otherwise: ^ast.Stmt
			#partial switch statement in node.derived {
			case ^ast.If_Stmt:
				body, otherwise = statement.body, statement.else_stmt
			case ^ast.When_Stmt:
				body, otherwise = statement.body, statement.else_stmt
			}
			for branch in ([]^ast.Stmt{body, otherwise}) {
				if branch == nil || otherwise == nil {
					continue
				}
				if block, is_block := branch.derived.(^ast.Block_Stmt); is_block && len(block.stmts) == 0 {
					(^int)(visitor.data)^ += 1
				}
			}
			return visitor
		},
	}
	for declaration in parsed(code).decls {
		ast.walk(&visitor, declaration)
	}
	return
}

@(private = "file")
declarations_of :: proc(code: string) -> []string {
	found := make([dynamic]string)
	for declaration in parsed(code).decls {
		append(&found, code[declaration.pos.offset:declaration.end.offset])
	}
	return found[:]
}

@(private = "file")
statement_at :: proc(code: string, offset: int) -> (found: ^ast.If_Stmt) {
	Search :: struct {
		offset: int,
		found:  ^ast.If_Stmt,
	}
	search := Search{offset, nil}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			search := (^Search)(visitor.data)
			if statement, is_if := node.derived.(^ast.If_Stmt); is_if && statement.pos.offset >= search.offset {
				if search.found == nil || statement.pos.offset < search.found.pos.offset {
					search.found = statement
				}
			}
			return visitor
		},
	}
	for declaration in parsed(code).decls {
		ast.walk(&visitor, declaration)
	}
	return search.found
}

@(private = "file")
has_else :: proc(code: string, offset: int) -> bool {
	statement := statement_at(code, offset)
	return statement != nil && statement.else_stmt != nil
}

@(private = "file")
snippet :: proc(code: string, offset: int) -> string {
	start := strings.last_index_byte(code[:min(offset, len(code))], '\n') + 1
	end := min(len(code), start + 600)
	for end > start && end < len(code) && code[end] & 0xc0 == 0x80 {
		end -= 1
	}
	return code[start:end]
}

@(private = "file")
compile_all :: proc(inverter: ^Inverter, name: string) -> string {
	for target in inverter.works {
		inverter.report.checks += 1
		if problem := check_with_compiler(testkit.path_in(inverter.directory, name), target); problem != "" {
			return problem
		}
	}
	return ""
}

@(private = "file")
check_partial_orders :: proc(inverter: ^Inverter, name: string, applied: []Applied, changed: map[string]string) {
	wrapped := make(map[string][dynamic]Applied)
	count := 0
	package_name := ""
	for one in applied {
		before := statement_at(inverter.original[one.path], one.place.offset)
		if before == nil || before.pos.offset != one.place.offset || one.kind == "when" {
			continue
		}
		rewritten := one
		flips := make([dynamic]string)
		operands := make([dynamic]string)
		flipped_in(inverter.original[one.path], before.cond, false, &flips, &operands)
		for flip, i in flips {
			replaced, was_replaced := strings.replace(rewritten.edit.text, flip, fmt.aprintf("(ravenls_probe_total(%s) && %s)", operands[i], flip), 1)
			if was_replaced {
				rewritten.edit.text = replaced
				count += 1
			}
		}
		if rewritten.edit.text != one.edit.text {
			if one.path not_in wrapped {
				wrapped[one.path] = make([dynamic]Applied)
			}
			append(&wrapped[one.path], rewritten)
			package_name = parsed(inverter.original[one.path]).pkg_name
		}
	}
	if count == 0 {
		return
	}
	probe := strings.concatenate({"package ", package_name, "\n\nimport ravenls_intrinsics \"base:intrinsics\"\n\n@(private)\nravenls_probe_total :: proc \"contextless\" (x: $T) -> bool where !ravenls_intrinsics.type_is_float(T), !ravenls_intrinsics.type_is_bit_set(T), !ravenls_intrinsics.type_is_complex(T), !ravenls_intrinsics.type_is_quaternion(T) {\n\treturn true\n}\n"})
	probe_path := strings.concatenate({name, "/", PROBE_FILE})
	testkit.write_file(inverter.directory, probe_path, probe)
	for path, ones in wrapped {
		code := inverter.original[path]
		all := make([dynamic]Applied)
		for one in applied {
			if one.path != path {
				continue
			}
			use := one
			for other in ones {
				if other.edit.start == one.edit.start {
					use = other
				}
			}
			append(&all, use)
		}
		testkit.write_file(inverter.directory, path, with_edits(code, path, all[:]) or_else code)
	}
	if problem := compile_all(inverter, name); problem != "" {
		append(&inverter.report.problems, fmt.aprintf("%s: a comparison of a partial order was turned around:\n%s", name, problem))
	}
	inverter.report.changed["comparisons turned around, checked to be a total order"] += count
	_ = os.remove(testkit.path_in(inverter.directory, probe_path))
	for path, result in changed {
		testkit.write_file(inverter.directory, path, result)
	}
}

@(private = "file")
flipped_in :: proc(code: string, expression: ^ast.Expr, is_negated: bool, flips, operands: ^[dynamic]string) {
	#partial switch node in expression.derived {
	case ^ast.Paren_Expr:
		flipped_in(code, node.expr, is_negated, flips, operands)
	case ^ast.Unary_Expr:
		if node.op.kind == .Not {
			flipped_in(code, node.expr, !is_negated, flips, operands)
		}
	case ^ast.Binary_Expr:
		opposite := ""
		#partial switch node.op.kind {
		case .Cmp_And, .Cmp_Or:
			flipped_in(code, node.left, is_negated, flips, operands)
			flipped_in(code, node.right, is_negated, flips, operands)
		case .Lt:
			opposite = ">="
		case .Gt:
			opposite = "<="
		case .Lt_Eq:
			opposite = ">"
		case .Gt_Eq:
			opposite = "<"
		}
		if opposite != "" && !is_negated {
			flip := strings.concatenate({code[node.left.pos.offset:node.op.pos.offset], opposite, code[node.op.pos.offset + len(node.op.text):node.right.end.offset]})
			append(flips, flip)
			left, right := code[node.left.pos.offset:node.left.end.offset], code[node.right.pos.offset:node.right.end.offset]
			append(operands, strings.concatenate({"(", left, ") if true else (", right, ")"}))
		}
	}
}
