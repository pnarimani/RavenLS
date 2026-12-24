package semantics

import "../../src/index"
import "../../src/lsp"
import "../../src/refactor"
import "../../src/request"
import "../../src/sema"
import "../../src/syntax"
import "../../src/text"
import "../testkit"
import "core:encoding/json"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Refactoring_Report :: struct {
	expressions: int,
	extracted:   int,
	restored:    int,
	replaced:    int,
	given_back:  int,
	values:      int,
	inlined:     int,
	across:      int,
	compiles:    int,
	runs:        int,
	not_offered: int,
	refused:     map[string]int,
	kept:        map[string]int,
	differences: [dynamic]string,
	problems:    [dynamic]string,
}

@(private = "file")
Name_Meaning :: struct {
	start, target: int,
	path:          string,
}

@(private = "file")
EXPRESSIONS :: "test/listExpressions"

@(private = "file")
VALUES :: "test/listValues"

@(private = "file")
MEANINGS :: "test/listMeanings"

@(private = "file")
METHODS := []request.Method {
	request.method(EXPRESSIONS, list_expressions, speed = .Slow),
	request.method(VALUES, list_values, speed = .Slow),
	request.method(MEANINGS, list_meanings, speed = .Slow),
}

@(private = "file")
Run :: struct {
	client:    ^testkit.Client,
	directory: string,
	packages:  []string,
	paths:     [dynamic]string,
	original:  map[string]string,
	compiled:  map[string]bool,
	output:    map[string]string,
	report:    ^Refactoring_Report,
	is_closed: bool,
}

@(private = "file")
Applied :: struct {
	path:     string,
	before:   map[string]string,
	position: lsp.Position,
}

refactor_and_check :: proc(t: ^testing.T, packages: []string, stride: int) -> (report: Refactoring_Report) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	for source in packages {
		copy_package(source, testkit.path_in(directory, os.base(source)))
	}
	testkit.configure_odin_root(directory, ODIN_ROOT)
	options := testkit.default_options()
	features := slice.to_dynamic(options.features, context.temp_allocator)
	append(&features, request.Feature{methods = METHODS})
	options.features = features[:]
	run := Run {
		client    = testkit.start_server_in(t, directory, options),
		directory = directory,
		packages  = packages,
		paths     = make([dynamic]string),
		original  = make(map[string]string),
		compiled  = make(map[string]bool),
		output    = make(map[string]string),
		report    = &report,
	}
	defer testkit.disconnect(run.client)
	for source in packages {
		collect_paths(testkit.path_in(directory, os.base(source)), os.base(source), &run.paths)
	}
	slice.sort(run.paths[:])
	for path in run.paths {
		run.original[path] = testkit.read_file(directory, path)
		testkit.open_document(run.client, path, run.original[path])
	}
	for source in packages {
		for target in TARGETS {
			run.compiled[strings.concatenate({source, target})] = check_with_compiler(testkit.path_in(directory, os.base(source)), target) == ""
		}
		if output, ok := run_program(testkit.path_in(directory, os.base(source))); ok {
			run.output[source] = output
		}
	}

	extracted := extract_expressions(&run, stride, is_all = false)
	report.extracted = len(extracted)
	check_results(&run, fmt.aprintf("%d extractions", report.extracted))
	inline_again(&run, extracted, &report.restored)
	restore(&run)
	replaced := extract_expressions(&run, stride, is_all = true)
	report.replaced = len(replaced)
	check_results(&run, fmt.aprintf("%d extractions of every occurrence", report.replaced))
	inline_again(&run, replaced, &report.given_back)
	restore(&run)
	report.inlined = inline_values(&run, stride)
	check_results(&run, fmt.aprintf("%d inlinings", report.inlined))
	restore(&run)
	run.is_closed = true
	report.across = inline_values(&run, stride)
	check_results(&run, fmt.aprintf("%d inlinings with the other files closed", report.across))
	return
}

@(private = "file")
extract_expressions :: proc(run: ^Run, stride: int, is_all: bool) -> []Applied {
	applied := make([dynamic]Applied)
	count := 0
	for path in run.paths {
		total := len(expressions_in(run, path))
		index := 0
		for i in 0 ..< total {
			count += 1
			if count % stride != 0 {
				continue
			}
			expressions := expressions_in(run, path)
			index = i + len(expressions) - total
			if index < 0 || index >= len(expressions) {
				continue
			}
			run.report.expressions += int(!is_all)
			step, ok := apply_action(run, path, expressions[index], lsp.REFACTOR_EXTRACT, {"Extract variable", "Extract constant"}, is_all = is_all)
			if ok {
				append(&applied, step)
			}
		}
	}
	return applied[:]
}

@(private = "file")
inline_again :: proc(run: ^Run, extracted: []Applied, restored: ^int) {
	#reverse for step in extracted {
		after := make(map[string]string, context.temp_allocator)
		for path in step.before {
			after[path] = testkit.code_at(run.client, path)
		}
		_, ok := apply_action(run, step.path, {step.position, step.position}, lsp.REFACTOR_INLINE, {"Inline variable", "Inline constant"}, &run.report.kept)
		is_same := true
		if !ok && len(run.report.differences) < 40 {
			lines := strings.split_lines(after[step.path], context.temp_allocator)
			from := int(step.position.line)
			append(&run.report.differences, fmt.aprintf("%s: not inlined: %s", step.path, strings.join(lines[from:min(from + 4, len(lines))], "\n")))
		}
		for path, code in step.before {
			if testkit.code_at(run.client, path) != code {
				is_same = false
				if ok && len(run.report.differences) < 40 {
					append(&run.report.differences, first_difference(path, code, testkit.code_at(run.client, path)))
				}
				testkit.change_document(run.client, path, code)
			}
		}
		restored^ += int(ok && is_same)
	}
}

@(private = "file")
inline_values :: proc(run: ^Run, stride: int) -> (inlined: int) {
	count := 0
	for path in run.paths {
		ensure_open(run, path)
		index := 0
		for {
			values := values_in(run, path)
			if index >= len(values) {
				break
			}
			count += 1
			if count % stride != 0 {
				index += 1
				continue
			}
			run.report.values += int(!run.is_closed)
			position := values[index]
			if _, ok := apply_action(run, path, {position, position}, lsp.REFACTOR_INLINE, {"Inline variable", "Inline constant"}); ok {
				inlined += 1
			}
			if len(values_in(run, path)) >= len(values) {
				index += 1
			}
		}
	}
	return
}

@(private = "file")
ensure_open :: proc(run: ^Run, path: string) {
	if path not_in run.client.documents {
		testkit.open_document(run.client, path, testkit.read_file(run.directory, path))
	}
}

@(private = "file")
close_others :: proc(run: ^Run, path: string) {
	for other in run.paths {
		if other != path && other in run.client.documents {
			testkit.save_document(run.client, other)
			testkit.close_document(run.client, other)
		}
	}
}

@(private = "file")
is_wanted :: proc(offered: string, titles: []string, is_all: bool) -> bool {
	for title in titles {
		if is_all && strings.has_prefix(offered, fmt.tprintf("%s, replace ", title)) || !is_all && offered == title {
			return true
		}
	}
	return false
}

@(private = "file")
apply_action :: proc(run: ^Run, path: string, range: lsp.Range, kind: string, titles: []string, refused: ^map[string]int = nil, is_all := false) -> (step: Applied, ok: bool) {
	refused := refused if refused != nil else &run.report.refused
	if run.is_closed {
		close_others(run, path)
	}
	params := lsp.Code_Action_Params{text_document = {testkit.uri_in(run.client, path)}, range = range}
	params.ctx.only = {kind}
	actions, _ := testkit.request_result(run.client, "textDocument/codeAction", params, []lsp.Code_Action, timeout = COMPARISON_TIMEOUT)
	action: lsp.Code_Action
	for candidate in actions {
		if is_wanted(candidate.title, titles, is_all) {
			action = candidate
		}
	}
	if action.title == "" {
		run.report.not_offered += int(!is_all && !run.is_closed)
		return
	}
	if disabled, is_disabled := action.disabled.?; is_disabled {
		refused[fmt.aprintf("%s: %s", action.title, general(disabled.reason))] += 1
		return
	}
	answer, answered := testkit.wait_for_answer(run.client, testkit.send_request(run.client, "codeAction/resolve", action), COMPARISON_TIMEOUT)
	if !answered || answer.error != "" {
		failure: struct {
			message: string,
		}
		lsp.decode(answer.error, &failure)
		refused[fmt.aprintf("%s, resolving: %s", action.title, general(failure.message))] += 1
		if len(run.report.differences) < 40 {
			lines := strings.split_lines(testkit.code_at(run.client, path), context.temp_allocator)
			append(&run.report.differences, fmt.aprintf("%s:%d: %q at %v: %s", path, range.start.line + 1, lines[range.start.line], range, failure.message))
		}
		return
	}
	resolved: lsp.Code_Action
	lsp.decode(answer.result, &resolved)
	edit, has_edit := resolved.edit.?
	if !has_edit {
		append(&run.report.problems, fmt.aprintf("%s: %q comes without an edit", path, action.title))
		return
	}
	step = {path = path, before = make(map[string]string)}
	if command, has_command := action.command.?; has_command && len(command.arguments) == 1 {
		step.position = position_of(command.arguments[0])
	}
	for uri, edits in edit.changes {
		changed := testkit.document_path(run.client, uri)
		ensure_open(run, changed)
		before := testkit.code_at(run.client, changed)
		step.before[changed] = before
		meant := meanings_in(run, changed)
		code, _ := text.apply_edits(before, edits, run.client.encoding)
		testkit.change_document(run.client, changed, code)
		compare_meanings(run, changed, before, edits, meant, action.title)
	}
	return step, len(edit.changes) > 0
}

@(private = "file")
position_of :: proc(argument: json.Value) -> (position: lsp.Position) {
	encoded, _ := json.marshal(argument)
	params: lsp.Text_Document_Position_Params
	lsp.decode(string(encoded), &params)
	return params.position
}

@(private = "file")
general :: proc(reason: string) -> string {
	result := strings.builder_make()
	is_quoted := false
	for character in reason {
		if character == '\'' || character == '"' {
			is_quoted = !is_quoted
			strings.write_rune(&result, '\'')
			if is_quoted {
				strings.write_string(&result, "..")
			}
			continue
		}
		if !is_quoted {
			strings.write_rune(&result, character)
		}
	}
	written := strings.to_string(result)
	if at := strings.index(written, " in /"); at >= 0 {
		return written[:at]
	}
	return written
}

@(private = "file")
compare_meanings :: proc(run: ^Run, path, before: string, edits: []lsp.Text_Edit, meant: []Name_Meaning, title: string) {
	Span :: struct {
		start, end, length: int,
	}
	lines := text.line_starts(before, context.temp_allocator)
	spans := make([dynamic]Span, context.temp_allocator)
	for edit in edits {
		append(&spans, Span{text.offset_at(before, lines, edit.range.start, run.client.encoding), text.offset_at(before, lines, edit.range.end, run.client.encoding), len(edit.new_text)})
	}
	slice.stable_sort_by(spans[:], proc(a, b: Span) -> bool {return a.start < b.start})
	moved :: proc(spans: []Span, offset: int) -> (int, bool) {
		result := offset
		for span in spans {
			if span.end <= offset {
				result += span.length - (span.end - span.start)
			} else if span.start <= offset {
				return 0, false
			}
		}
		return result, true
	}
	now := make(map[int]Name_Meaning, context.temp_allocator)
	for meaning in meanings_in(run, path) {
		now[meaning.start] = meaning
	}
	for meaning in meant {
		start := moved(spans[:], meaning.start) or_continue
		target := meaning.target
		if strings.has_suffix(meaning.path, path) {
			target = moved(spans[:], meaning.target) or_continue
		}
		found, is_found := now[start]
		if !is_found || found.path != meaning.path || found.target != target {
			line := strings.count(before[:meaning.start], "\n") + 1
			word_end := meaning.start
			for word_end < len(before) && index.is_word_byte(before[word_end]) {
				word_end += 1
			}
			append(&run.report.problems, fmt.aprintf("%s:%d: %q means something else after %q: %v instead of %v, %v", path, line, before[meaning.start:word_end], title, found, Name_Meaning{start, target, meaning.path}, edits))
			return
		}
	}
}

@(private = "file")
first_difference :: proc(path, before, after: string) -> string {
	first, second := before, after
	line := 0
	for {
		line += 1
		a, more_a := strings.split_lines_iterator(&first)
		b, more_b := strings.split_lines_iterator(&second)
		if !more_a && !more_b {
			return fmt.aprintf("%s: differs at the end", path)
		}
		if a != b || more_a != more_b {
			return fmt.aprintf("%s:%d: %q became %q", path, line, strings.trim_space(a), strings.trim_space(b))
		}
	}
}

@(private = "file")
check_results :: proc(run: ^Run, after: string) {
	for path in run.paths {
		if path in run.client.documents {
			testkit.save_document(run.client, path)
		}
	}
	for source in run.packages {
		directory := testkit.path_in(run.directory, os.base(source))
		for target in TARGETS {
			if !run.compiled[strings.concatenate({source, target})] {
				continue
			}
			run.report.compiles += 1
			if problem := check_with_compiler(directory, target); problem != "" {
				append(&run.report.problems, fmt.aprintf("%s does not compile for %s after %s: %s", os.base(source), target, after, problem))
			}
		}
		if expected, has_output := run.output[source]; has_output {
			run.report.runs += 1
			if output, ok := run_program(directory); !ok || output != expected {
				append(&run.report.problems, fmt.aprintf("%s behaves differently after %s:\n%s\ninstead of:\n%s", os.base(source), after, output, expected))
			}
		}
	}
}

@(private = "file")
restore :: proc(run: ^Run) {
	for path in run.paths {
		ensure_open(run, path)
		if testkit.code_at(run.client, path) != run.original[path] {
			testkit.change_document(run.client, path, run.original[path])
		}
		testkit.save_document(run.client, path)
	}
}

@(private = "file")
run_program :: proc(directory: string) -> (output: string, ok: bool) {
	main_file := testkit.path_in(directory, "main.odin")
	if !os.exists(main_file) {
		return
	}
	binary := strings.concatenate({directory, ".program"})
	state, written, errors, run_error := os.process_exec({command = {"odin", "run", directory, fmt.aprintf("-out:%s", binary)}}, context.allocator)
	if run_error != nil || !state.success {
		return string(errors), false
	}
	return string(written), true
}

@(private = "file")
expressions_in :: proc(run: ^Run, path: string) -> []lsp.Range {
	ranges, _ := testkit.request_result(run.client, EXPRESSIONS, lsp.Text_Document_Params{{testkit.uri_in(run.client, path)}}, []lsp.Range, timeout = COMPARISON_TIMEOUT)
	return ranges
}

@(private = "file")
values_in :: proc(run: ^Run, path: string) -> []lsp.Position {
	positions, _ := testkit.request_result(run.client, VALUES, lsp.Text_Document_Params{{testkit.uri_in(run.client, path)}}, []lsp.Position, timeout = COMPARISON_TIMEOUT)
	return positions
}

@(private = "file")
meanings_in :: proc(run: ^Run, path: string) -> []Name_Meaning {
	meanings, _ := testkit.request_result(run.client, MEANINGS, lsp.Text_Document_Params{{testkit.uri_in(run.client, path)}}, []Name_Meaning, timeout = COMPARISON_TIMEOUT)
	return meanings
}

@(private = "file")
Collected :: struct {
	file:        ^syntax.File,
	expressions: [dynamic]^ast.Node,
	values:      [dynamic]int,
	depth:       int,
}

@(private = "file")
collect :: proc(ctx: ^request.Context) -> ^Collected {
	collected := new(Collected)
	collected.file = ctx.file
	collected.expressions = make([dynamic]^ast.Node)
	collected.values = make([dynamic]int)
	visitor := ast.Visitor {
		data = collected,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			collected := (^Collected)(visitor.data)
			if node == nil {
				return nil
			}
			if declaration, is_value := node.derived.(^ast.Value_Decl); is_value {
				for name in declaration.names {
					if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name != "_" {
						append(&collected.values, ident.pos.offset)
					}
				}
			}
			#partial switch _ in node.derived {
			case ^ast.Ident, ^ast.Field_Value, ^ast.Paren_Expr:
			case ^ast.Proc_Type, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Array_Type, ^ast.Pointer_Type, ^ast.Dynamic_Array_Type, ^ast.Map_Type:
			case:
				if refactor.is_expression(node) {
					append(&collected.expressions, node)
				}
			}
			return visitor
		},
	}
	for declaration in syntax.tree(ctx.file).decls {
		syntax.walk_with_bodies(&visitor, ctx.file, declaration, syntax.PARSE_AGAIN)
	}
	return collected
}

@(private = "file")
list_expressions :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []lsp.Range {
	collected := collect(ctx)
	ranges := make([dynamic]lsp.Range)
	for node in collected.expressions {
		append(&ranges, request.range_of(ctx, ctx.file, node.pos.offset, node.end.offset))
	}
	return ranges[:]
}

@(private = "file")
list_values :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []lsp.Position {
	collected := collect(ctx)
	positions := make([dynamic]lsp.Position)
	for offset in collected.values {
		append(&positions, request.range_of(ctx, ctx.file, offset, offset).start)
	}
	return positions[:]
}

@(private = "file")
list_meanings :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []Name_Meaning {
	meanings := make([dynamic]Name_Meaning)
	for name in sema.occurrences_at(&ctx.resolver, ctx.file, refactor.identifiers_in(ctx.file.text, 0, len(ctx.file.text))) {
		if target, ok := sema.target_of(&ctx.resolver, name.written); ok {
			append(&meanings, Name_Meaning{name.start, target.offset, target.path})
		}
	}
	return meanings[:]
}
