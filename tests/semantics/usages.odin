package semantics

import "../../src/index"
import "../../src/request"
import "../../src/sema"
import "../../src/usages"
import "../testkit"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import export "core:odin/tool-format"

Usage_Params :: struct {
	directory: string,
	stride:    int,
}

Usage_Report :: struct {
	problem:      string,
	declarations: int,
	agreed:       int,
	missing:      []string,
	wrong:        []string,
	unverified:   int,
	aliased:      int,
	generic:      int,
}

USAGE_METHOD :: "test/compareUsages"
COMPARISON_TIMEOUT :: 10 * time.Minute

@(private)
USAGE_METHODS := []request.Method{request.method(USAGE_METHOD, compare_usages, speed = .Slow)}

compare_usages_in :: proc(client: ^testkit.Client, directory: string, stride := 1, loc := #caller_location) -> Usage_Report {
	answered, _ := testkit.request_result(client, USAGE_METHOD, Usage_Params{directory, stride}, Usage_Report, loc, COMPARISON_TIMEOUT)
	report := answered
	report.problem = strings.clone(answered.problem)
	report.missing = clone_all(answered.missing)
	report.wrong = clone_all(answered.wrong)
	return report
}

@(private = "file")
clone_all :: proc(texts: []string) -> []string {
	clones := make([]string, len(texts))
	for text, i in texts {
		clones[i] = strings.clone(text)
	}
	return clones
}

start_for_usages :: proc(t: ^testing.T, directory: string) -> ^testkit.Client {
	options := testkit.default_options()
	options.features = {{methods = USAGE_METHODS}}
	return testkit.start_server_in(t, directory, options)
}

@(private = "file")
Spot :: struct {
	path:   string,
	offset: int,
}

@(private = "file")
Answers :: struct {
	uses:   map[Spot][dynamic]Spot,
	behind: map[Spot][dynamic]Spot,
	kinds:  map[Spot]export.Entity_Kind,
	texts:  map[string]string,
}

@(private = "file")
Comparison_Of_Usages :: struct {
	directory: string,
	found:     map[Spot]bool,
	is_alias:  bool,
}

@(private = "file")
compare_usages :: proc(ctx: ^request.Context, params: Usage_Params) -> (report: Usage_Report) {
	exported, problem := ask_compiler(params.directory, "")
	if problem != "" {
		return {problem = problem}
	}
	answers := collect_answers(&exported)
	missing, wrong := make([dynamic]string), make([dynamic]string)
	for file in exported.exported {
		path := exported.files[file.file]
		answers.texts[path] = request.file_at(ctx, path).text
	}
	count := 0
	for file in exported.exported {
		path := exported.files[file.file]
		last := -1
		for i := 0; i < len(file.definitions); i += 2 {
			offset := int(file.definitions[i])
			entity := &exported.entities[file.definitions[i + 1]]
			if entity.name == "_" || entity.name == "" || offset == last || entity.offset != offset {
				continue
			}
			last = offset
			count += 1
			if count % params.stride != 0 {
				continue
			}
			report.declarations += 1
			compare_declaration(ctx, &answers, params.directory, {path, offset}, entity, &report, &missing, &wrong)
		}
	}
	report.missing = missing[:]
	report.wrong = wrong[:]
	return
}

@(private = "file")
collect_answers :: proc(exported: ^export.Semantics) -> (answers: Answers) {
	for file in exported.exported {
		path := exported.files[file.file]
		for i := 0; i < len(file.uses); i += 2 {
			entity := exported.entities[file.uses[i + 1]]
			use := Spot{path, int(file.uses[i])}
			declared := Spot{exported.files[entity.file], entity.offset} if entity.file >= 0 else Spot{entity.name, -1}
			add(&answers.uses, declared, use)
			add(&answers.behind, use, declared)
			answers.kinds[declared] = entity.kind
		}
	}
	return
}

@(private = "file")
add :: proc(spots: ^map[Spot][dynamic]Spot, key, value: Spot) {
	if key not_in spots {
		spots[key] = make([dynamic]Spot)
	}
	append(&spots[key], value)
}

@(private = "file")
compare_declaration :: proc(ctx: ^request.Context, answers: ^Answers, directory: string, declared: Spot, entity: ^export.Entity, report: ^Usage_Report, missing, wrong: ^[dynamic]string) {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	subject, is_known := usages.subject_at(&search, request.file_at(ctx, declared.path), declared.offset, .Name)
	if !is_known {
		append(missing, fmt.aprintf("%s: %v %s is unknown", describe(answers, declared), entity.kind, entity.name))
		return
	}
	comparison := Comparison_Of_Usages{directory, make(map[Spot]bool), false}
	usages.visit(&search, &subject, &comparison, proc(usage: ^usages.Usage, comparison: ^Comparison_Of_Usages) {
		if os.dir(usage.file.path) == comparison.directory {
			comparison.found[{strings.clone(usage.file.path), usage.start}] = usage.role == .Declaration
			comparison.is_alias ||= usage.role == .Declaration && is_alias(usage.path)
		}
	})
	for use in answers.uses[declared] {
		switch {
		case use in comparison.found:
			report.agreed += 1
		case name_at(answers, use) != entity.name && is_function(entity.kind) && !is_group_call(ctx, use):
			report.aliased += 1
		case is_in_generic(ctx, use):
			report.generic += 1
		case:
			append(missing, fmt.aprintf("%s: %v %s is used in %s", describe(answers, declared), entity.kind, entity.name, describe(answers, use)))
		}
	}
	for use, is_declaration in comparison.found {
		targets := answers.behind[use]
		switch {
		case is_declaration || contains_spot(targets[:], declared):
		case len(targets) == 0:
			report.unverified += 1
		case comparison.is_alias:
			report.aliased += 1
		case is_function(entity.kind) && is_in_generic(ctx, use):
			report.generic += 1
		case is_explained(answers, use, entity, targets[:]):
			report.agreed += 1
		case:
			append(wrong, fmt.aprintf("%s: %v %s is not used in %s, that is %s", describe(answers, declared), entity.kind, entity.name, describe(answers, use), describe(answers, targets[0])))
		}
	}
}

@(private = "file")
is_function :: proc(kind: export.Entity_Kind) -> bool {
	return kind == .Procedure || kind == .Group || kind == .Library
}

@(private = "file")
is_alias :: proc(path: []^ast.Node) -> bool {
	for node in path {
		declaration := node.derived.(^ast.Value_Decl) or_continue
		if len(declaration.values) != 1 || declaration.is_mutable {
			return false
		}
		#partial switch _ in declaration.values[0].derived {
		case ^ast.Ident, ^ast.Selector_Expr:
			return true
		}
		return false
	}
	return false
}

@(private = "file")
occurrence_in :: proc(ctx: ^request.Context, spot: Spot) -> (occurrence: sema.Occurrence, ok: bool) {
	return sema.occurrence_at(&ctx.resolver, request.file_at(ctx, spot.path), spot.offset, context.temp_allocator)
}

@(private = "file")
is_group_call :: proc(ctx: ^request.Context, spot: Spot) -> bool {
	occurrence, is_found := occurrence_in(ctx, spot)
	return is_found && occurrence.written != nil && occurrence.written.kind == .Group
}

@(private = "file")
is_in_generic :: proc(ctx: ^request.Context, spot: Spot) -> bool {
	occurrence, _ := occurrence_in(ctx, spot)
	for node in occurrence.path {
		if literal, is_procedure := node.derived.(^ast.Proc_Lit); is_procedure && literal.type.generic {
			return true
		}
	}
	return false
}

@(private = "file")
name_at :: proc(answers: ^Answers, spot: Spot) -> string {
	text := answers.texts[spot.path]
	end := spot.offset
	for end < len(text) && index.is_word_byte(text[end]) {
		end += 1
	}
	return text[spot.offset:end]
}

@(private = "file")
contains_spot :: proc(spots: []Spot, wanted: Spot) -> bool {
	for spot in spots {
		if spot == wanted {
			return true
		}
	}
	return false
}

@(private = "file")
is_explained :: proc(answers: ^Answers, use: Spot, entity: ^export.Entity, targets: []Spot) -> bool {
	kind := answers.kinds[targets[0]]
	#partial switch entity.kind {
	case .Group:
		return kind == .Procedure
	case .Field:
		return kind == .Variable || kind == .Parameter || kind == .Field
	}
	return false
}

@(private = "file")
describe :: proc(answers: ^Answers, spot: Spot) -> string {
	text, is_known := answers.texts[spot.path]
	if !is_known || spot.offset < 0 {
		return fmt.aprintf("%s", spot.path)
	}
	line_start := strings.last_index_byte(text[:spot.offset], '\n') + 1
	line_end := strings.index_byte(text[spot.offset:], '\n')
	line := text[line_start:spot.offset + line_end] if line_end >= 0 else text[line_start:]
	return fmt.aprintf("%s(%d:%d) `%s`", os.base(spot.path), strings.count(text[:spot.offset], "\n") + 1, spot.offset - line_start + 1, strings.trim_space(line))
}
