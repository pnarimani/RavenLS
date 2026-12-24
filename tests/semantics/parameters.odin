package semantics

import "../../src/lsp"
import "../../src/request"
import "../../src/syntax"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Parameter_Report :: struct {
	parameters:  int,
	deleted:     int,
	expressions: int,
	extracted:   int,
	returned:    int,
	tried_back:  int,
	compiles:    int,
	runs:        int,
	not_offered: int,
	refused:     map[string]int,
	differences: [dynamic]string,
	problems:    [dynamic]string,
}

@(private = "file")
PARAMETERS :: "test/listParameters"

@(private = "file")
CHECKED_TARGETS := []string{"darwin_arm64", "linux_amd64", "windows_amd64"}

refactor_parameters :: proc(t: ^testing.T, packages: []string, parameter_stride, expression_stride: int) -> (report: Parameter_Report) {
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	for source in packages {
		copy_package(source, testkit.path_in(directory, os.base(source)))
	}
	testkit.configure_odin_root(directory, ODIN_ROOT)
	options := testkit.default_options()
	features := slice.to_dynamic(options.features, context.temp_allocator)
	methods := slice.to_dynamic(METHODS)
	append(&methods, request.method(PARAMETERS, list_parameters, speed = .Slow))
	append(&features, request.Feature{methods = methods[:]})
	options.features = features[:]
	shared := Refactoring_Report{}
	run := Run {
		client    = testkit.start_server_in(t, directory, options),
		directory = directory,
		packages  = packages,
		paths     = make([dynamic]string),
		original  = make(map[string]string),
		compiled  = make(map[string]bool),
		output    = make(map[string]string),
		report    = &shared,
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
		for target in CHECKED_TARGETS {
			run.compiled[strings.concatenate({source, target})] = check_with_compiler(testkit.path_in(directory, os.base(source)), target) == ""
		}
		if output, ok := run_program(testkit.path_in(directory, os.base(source))); ok {
			run.output[source] = output
		}
	}
	delete_parameters(&run, parameter_stride, &report)
	if expression_stride > 0 {
		extract_parameters(&run, expression_stride, &report)
	}
	report.not_offered += shared.not_offered
	report.compiles += shared.compiles
	report.runs += shared.runs
	for reason, count in shared.refused {
		report.refused[reason] += count
	}
	append(&report.problems, ..shared.problems[:])
	append(&report.differences, ..shared.differences[:])
	return
}

@(private = "file")
delete_parameters :: proc(run: ^Run, stride: int, report: ^Parameter_Report) {
	count := 0
	for path in run.paths {
		for position in parameters_in(run, path) {
			count += 1
			if count % stride != 0 {
				continue
			}
			report.parameters += 1
			step, ok := apply_action(run, path, {position, position}, lsp.REFACTOR_REWRITE, {"Delete parameter"})
			if !ok {
				continue
			}
			report.deleted += 1
			check_step(run, step, fmt.aprintf("deleting the parameter at %s:%d", path, position.line + 1))
		}
	}
}

@(private = "file")
extract_parameters :: proc(run: ^Run, stride: int, report: ^Parameter_Report) {
	count := 0
	for path in run.paths {
		for range in expressions_in(run, path) {
			count += 1
			if count % stride != 0 {
				continue
			}
			report.expressions += 1
			title := "Extract parameter"
			if count % (stride * 5) == 0 {
				title = "Extract parameter with a default value"
			}
			before := testkit.code_at(run.client, path)
			step, ok := apply_action(run, path, range, lsp.REFACTOR_EXTRACT, {title})
			if !ok {
				continue
			}
			report.extracted += 1
			after := fmt.aprintf("extracting at %s:%d", path, range.start.line + 1)
			check_step(run, step, after, is_kept = true)
			take_back(run, path, step, range_text(run, before, range), report)
			for changed, code in step.before {
				testkit.change_document(run.client, changed, code)
				testkit.save_document(run.client, changed)
			}
		}
	}
}

@(private = "file")
range_text :: proc(run: ^Run, code: string, range: lsp.Range) -> string {
	lines := text.line_starts(code, context.temp_allocator)
	start := text.offset_at(code, lines, range.start, run.client.encoding)
	end := text.offset_at(code, lines, range.end, run.client.encoding)
	return code[start:end]
}

@(private = "file")
check_step :: proc(run: ^Run, step: Applied, after: string, is_kept := false) {
	before := len(run.report.problems)
	check_results(run, after)
	if len(run.report.problems) > before {
		for changed in step.before {
			append(&run.report.problems, first_difference(changed, step.before[changed], testkit.code_at(run.client, changed)))
		}
	}
	if is_kept {
		return
	}
	for changed, code in step.before {
		testkit.change_document(run.client, changed, code)
		testkit.save_document(run.client, changed)
	}
}

@(private = "file")
take_back :: proc(run: ^Run, path: string, step: Applied, expression: string, report: ^Parameter_Report) {
	code := testkit.code_at(run.client, path)
	lines := text.line_starts(code, context.temp_allocator)
	start := text.offset_at(code, lines, step.position, run.client.encoding)
	end := start
	for end < len(code) && is_word_byte(code[end]) {
		end += 1
	}
	if end == start {
		return
	}
	declared, _ := testkit.request_result(run.client, "textDocument/definition", lsp.Text_Document_Position_Params{{testkit.uri_in(run.client, path)}, step.position}, []lsp.Location, timeout = COMPARISON_TIMEOUT)
	if len(declared) != 1 {
		return
	}
	restored := strings.concatenate({code[:start], expression, code[end:]})
	report.tried_back += 1
	testkit.change_document(run.client, path, restored)
	position := declared[0].range.start
	deleted, ok := apply_action(run, path, {position, position}, lsp.REFACTOR_REWRITE, {"Delete parameter"}, &report.refused)
	if !ok {
		return
	}
	is_same := true
	for changed, original in step.before {
		if testkit.code_at(run.client, changed) != original {
			is_same = false
			if len(report.differences) < 20 {
				append(&report.differences, first_difference(changed, original, testkit.code_at(run.client, changed)))
			}
		}
	}
	for changed, original in deleted.before {
		if _, is_known := step.before[changed]; !is_known && testkit.code_at(run.client, changed) != original {
			is_same = false
		}
	}
	report.returned += int(is_same)
}

@(private = "file")
is_word_byte :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
		return true
	}
	return false
}

@(private = "file")
parameters_in :: proc(run: ^Run, path: string) -> []lsp.Position {
	positions, _ := testkit.request_result(run.client, PARAMETERS, lsp.Text_Document_Params{{testkit.uri_in(run.client, path)}}, []lsp.Position, timeout = COMPARISON_TIMEOUT)
	return positions
}

@(private = "file")
list_parameters :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []lsp.Position {
	Collected :: struct {
		offsets: [dynamic]int,
	}
	collected := Collected{make([dynamic]int)}
	visitor := ast.Visitor {
		data = &collected,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			declaration, is_value := node.derived.(^ast.Value_Decl)
			if !is_value || declaration.is_mutable {
				return visitor
			}
			for value in declaration.values {
				literal := value.derived.(^ast.Proc_Lit) or_continue
				if literal.type == nil || literal.type.params == nil {
					continue
				}
				for field in literal.type.params.list {
					for name in field.names {
						if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name != "_" {
							append(&(^Collected)(visitor.data).offsets, ident.pos.offset)
						}
					}
				}
			}
			return visitor
		},
	}
	for declaration in syntax.tree(ctx.file).decls {
		syntax.walk_with_bodies(&visitor, ctx.file, declaration, syntax.PARSE_AGAIN)
	}
	positions := make([dynamic]lsp.Position)
	for offset in collected.offsets {
		append(&positions, request.range_of(ctx, ctx.file, offset, offset).start)
	}
	return positions[:]
}
