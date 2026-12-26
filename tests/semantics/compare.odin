package semantics

import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "core:fmt"
import "core:odin/ast"
import export "core:odin/tool-format"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

Aspect :: enum {
	Declaration,
	Kind,
	Type,
	Value,
}

Counts :: struct {
	names:      int,
	agreed:     [Aspect]int,
	accepted:   [Aspect]int,
	unverified: [Aspect]int,
}

Difference :: struct {
	aspect:      Aspect,
	place, name: string,
	cause:       string,
	ours:        string,
	theirs:      string,
}

Report :: struct {
	package_name: string,
	counts:       Counts,
	differences:  [dynamic]Difference,
	accepted:     [Reason]int,
	problem:      string,
}

compare_package :: proc(resolver: ^testkit.Resolver, name, directory: string, target := "", allocator := context.allocator) -> (report: Report) {
	context.allocator = allocator
	report.package_name = name
	report.differences = make([dynamic]Difference)
	answers, problem := ask_compiler(directory, target)
	if problem != "" {
		report.problem = problem
		return
	}
	for exported in answers.exported {
		path := answers.files[exported.file]
		file := snapshot.hold_file(&resolver.files, path)
		if file == nil {
			append(&report.differences, Difference{place = path, cause = "unreadable file"})
			continue
		}
		compare_file(resolver, &answers, exported, file, &report)
	}
	return
}

rate :: proc(counts: Counts, aspect: Aspect) -> f64 {
	return 100 * f64(counts.agreed[aspect] + counts.accepted[aspect]) / f64(max(counts.names - counts.unverified[aspect], 1))
}

add_counts :: proc(total: ^Counts, counts: Counts) {
	total.names += counts.names
	for aspect in Aspect {
		total.agreed[aspect] += counts.agreed[aspect]
		total.accepted[aspect] += counts.accepted[aspect]
		total.unverified[aspect] += counts.unverified[aspect]
	}
}

agreement :: proc(counts: Counts, aspect: Aspect) -> f64 {
	return 100 * f64(counts.agreed[aspect]) / f64(max(counts.names - counts.unverified[aspect], 1))
}

ask_compiler :: proc(directory, target: string, error_text: ^string = nil, flags: []string = nil) -> (answers: export.Semantics, problem: string) {
	output, error := os.create_temp_file("", "ravenls-semantics-*", {})
	if error != nil {
		return {}, "could not create a temporary file"
	}
	path := os.name(output)
	path = strings.clone(path)
	os.close(output)
	defer os.remove(path)
	command := make([dynamic]string)
	append(&command, "odin", "check", directory, "-no-entry-point", "-export-semantics:json", fmt.aprintf("-export-semantics-file:%s", path), "-max-error-count:100000")
	if target != "" {
		append(&command, fmt.aprintf("-target:%s", target))
	}
	append(&command, ..flags)
	_, _, errors, run_error := os.process_exec({command = command[:]}, context.allocator)
	if run_error != nil {
		return {}, "could not run the compiler"
	}
	if error_text != nil && strings.contains(string(errors), "Error") {
		error_text^ = string(errors)[:min(len(errors), 600)]
	}
	content, read_error := os.read_entire_file(path, context.allocator)
	if read_error != nil || len(content) == 0 {
		return {}, fmt.aprintf("the compiler exported nothing: %s", string(errors)[:min(len(errors), 300)])
	}
	if export.unmarshal_semantics(content, &answers) != nil {
		return {}, "the export is unreadable"
	}
	for &file in answers.files {
		file, _ = os.clean_path(file, context.allocator)
	}
	return
}

@(private)
compare_file :: proc(resolver: ^testkit.Resolver, answers: ^export.Semantics, exported: export.Exported_File, file: ^syntax.File, report: ^Report) {
	session := &resolver.session
	ours := make(map[int]^sema.Symbol)
	generics := generic_procedures(file)
	for name in sema.names_in(session, file) {
		ours[name.start] = name.symbol
	}
	for pairs, order in ([][]i32{exported.uses, exported.definitions}) {
		follows_aliases := order == 0
		for i := 0; i < len(pairs); {
			offset := int(pairs[i])
			entities := make([dynamic]^export.Entity)
			for ; i < len(pairs) && int(pairs[i]) == offset; i += 2 {
				append(&entities, &answers.entities[pairs[i + 1]])
			}
			compare_name(session, answers, file, offset, ours[offset], entities[:], follows_aliases, is_inside(generics, offset), report)
		}
	}
}

@(private = "file")
Extent :: struct {
	start, end: int,
}

@(private = "file")
generic_procedures :: proc(file: ^syntax.File) -> []Extent {
	extents := make([dynamic]Extent)
	visitor := ast.Visitor {
		data = &extents,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			if literal, is_literal := node.derived.(^ast.Proc_Lit); is_literal && literal.type != nil {
				source := file_text(literal)
				if strings.contains(source[literal.type.pos.offset:literal.type.end.offset], "$") {
					append((^[dynamic]Extent)(visitor.data), Extent{literal.pos.offset, literal.end.offset})
				}
			}
			return visitor
		},
	}
	context.user_ptr = file
	file_text :: proc(_: ^ast.Proc_Lit) -> string {
		return (^syntax.File)(context.user_ptr).text
	}
	for declaration in syntax.tree(file).decls {
		syntax.walk_with_bodies(&visitor, file, declaration, syntax.PARSE_AGAIN)
	}
	return extents[:]
}

@(private = "file")
is_inside :: proc(extents: []Extent, offset: int) -> bool {
	for extent in extents {
		if extent.start <= offset && offset < extent.end {
			return true
		}
	}
	return false
}

@(private = "file")
compare_name :: proc(session: ^sema.Session, answers: ^export.Semantics, file: ^syntax.File, offset: int, symbol: ^sema.Symbol, entities: []^export.Entity, follows_aliases, is_in_generic: bool, report: ^Report) {
	end := offset
	for end < len(file.text) && (file.text[end] == '_' || file.text[end] >= 0x80 || ('0' <= file.text[end] && file.text[end] <= '9') || ('a' <= file.text[end] && file.text[end] <= 'z') || ('A' <= file.text[end] && file.text[end] <= 'Z')) {
		end += 1
	}
	name := file.text[offset:end]
	if name == "" || name == "_" {
		return
	}
	report.counts.names += 1
	ours := describe_symbol(session, symbol, follows_aliases)
	for aspect in Aspect {
		is_agreed, is_accepted: bool
		has_answer := aspect != .Type
		reason: Reason
		theirs: string
		for entity in entities {
			described := describe_entity(answers, entity)
			is_agreed ||= ours[aspect] == described[aspect]
			is_agreed ||= aspect == .Value && is_same_number(ours[.Value], described[.Value])
			is_agreed ||= aspect == .Declaration && entity.file < 0 && symbol != nil && symbol.name == entity.name
			if !is_accepted {
				reason, is_accepted = find_reason(aspect, {session, symbol, entity, ours, described, is_in_generic})
			}
			has_answer ||= entity.type >= 0
			theirs = described[aspect]
		}
		if is_agreed {
			report.counts.agreed[aspect] += 1
			continue
		}
		if !has_answer {
			report.counts.unverified[aspect] += 1
			continue
		}
		if is_accepted {
			report.counts.accepted[aspect] += 1
			report.accepted[reason] += 1
			continue
		}
		line := strings.count(file.text[:offset], "\n") + 1
		append(
			&report.differences,
			Difference {
				aspect = aspect,
				place = fmt.aprintf("%s(%d)", file.path, line),
				name = strings.clone(name),
				ours = ours[aspect],
				theirs = theirs,
				cause = cause_of(aspect, symbol, entities[len(entities) - 1], ours, theirs),
			},
		)
	}
}

@(private = "file")
describe_symbol :: proc(session: ^sema.Session, symbol: ^sema.Symbol, follows_aliases: bool) -> (facts: [Aspect]string) {
	if symbol == nil {
		return {.Declaration = "nothing", .Kind = "nothing", .Type = "nothing", .Value = "nothing"}
	}
	declared := aliased_procedure(symbol) if follows_aliases else symbol
	for follows_aliases && declared.kind == .Library && declared.alias != nil {
		declared = declared.alias
	}
	facts[.Kind] = fmt.aprint(declared.kind)
	facts[.Declaration] = strings.clone(declared.name)
	site, is_declared := sema.declaration_of(session, declared)
	if is_declared && declared.file != nil && declared.kind != .Builtin {
		start := site.start
		facts[.Declaration] = fmt.aprintf("%s at %s:%d", declared.name, base_name(site.file.path), start)
	}
	type := sema.type_of(session, declared)
	facts[.Value] = "none" if declared.kind != .Constant || declared.value == nil else sema.text_of_value(declared.value)
	facts[.Type] = "none" if type == nil else sema.text_of_definition(session, type) if declared.kind == .Type else sema.text_of_type(session, type)
	return
}

@(private = "file")
aliased_procedure :: proc(symbol: ^sema.Symbol) -> ^sema.Symbol {
	declared := symbol
	for declared.kind == .Procedure && declared.alias != nil {
		declared = declared.alias
	}
	return declared
}

@(private = "file")
describe_entity :: proc(answers: ^export.Semantics, entity: ^export.Entity) -> (facts: [Aspect]string) {
	facts[.Kind] = fmt.aprint(entity.kind)
	facts[.Declaration] = entity.name
	if entity.file >= 0 && entity.kind != .Builtin {
		facts[.Declaration] = fmt.aprintf("%s at %s:%d", entity.name, base_name(answers.files[entity.file]), entity.offset)
	}
	facts[.Value] = "none" if entity.value == "" else entity.value
	facts[.Type] = answers.types[entity.type] if entity.type >= 0 else "none"
	return
}

@(private = "file")
is_same_number :: proc(ours, theirs: string) -> bool {
	a, is_a_number := strconv.parse_f64(ours)
	numerator, _, denominator := strings.partition(theirs, "/")
	b, is_b_number := strconv.parse_f64(numerator)
	if divisor, is_fraction := strconv.parse_f64(denominator); is_fraction {
		b /= divisor
	}
	return is_a_number && is_b_number && abs(a - b) <= 1e-6 * max(abs(a), abs(b))
}

@(private)
base_name :: proc(path: string) -> string {
	return os.base(path)
}

@(private = "file")
cause_of :: proc(aspect: Aspect, symbol: ^sema.Symbol, entity: ^export.Entity, ours: [Aspect]string, theirs: string) -> string {
	if symbol == nil {
		return fmt.aprintf("%v is unknown to us", entity.kind)
	}
	switch aspect {
	case .Declaration:
		return fmt.aprintf("%s instead of %v", ours[.Kind], entity.kind)
	case .Kind:
		return fmt.aprintf("%s instead of %s", ours[.Kind], theirs)
	case .Value:
		return "no value" if ours[.Value] == "none" else "no value for the compiler" if theirs == "none" else "another value"
	case .Type:
		return fmt.aprintf("type of %v", entity.kind) if ours[.Type] != "none" && ours[.Type] != "unknown" else fmt.aprintf("no type for %v", entity.kind)
	}
	return ""
}

Group :: struct {
	aspect:   Aspect,
	cause:    string,
	count:    int,
	examples: [dynamic]Difference,
}

group_differences :: proc(differences: []Difference, examples_per_group: int) -> []Group {
	indices := make(map[string]int)
	groups := make([dynamic]Group)
	for difference in differences {
		key := fmt.aprintf("%v/%s", difference.aspect, difference.cause)
		index, is_known := indices[key]
		if !is_known {
			index = len(groups)
			indices[key] = index
			append(&groups, Group{aspect = difference.aspect, cause = difference.cause, examples = make([dynamic]Difference)})
		}
		groups[index].count += 1
		if len(groups[index].examples) < examples_per_group {
			append(&groups[index].examples, difference)
		}
	}
	slice.sort_by(groups[:], proc(a, b: Group) -> bool {
		return a.count > b.count
	})
	return groups[:]
}
