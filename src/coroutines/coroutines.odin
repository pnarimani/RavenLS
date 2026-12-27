package coroutines

import "../index"
import "../sema"
import "../snapshot"
import "../syntax"
import "core:odin/ast"
import "core:slice"
import "core:strings"

Rule :: enum u8 {
	Pending_Defer,
	Pending_Guard,
	Reused_Memory,
	Wrong_Release,
	Growing_Memory,
	Lost_Variable,
	Impossible_Pause,
	Escaping_Memory,
	Outlived_Memory,
	Busy_Loop,
}

@(private = "file")
FIXABLE := [?]string {
	"This is skipped if the coroutine is stopped",
	"may be reused while",
	"uses another allocator than this memory",
}

is_fixable :: proc(message: string) -> bool {
	for part in FIXABLE {
		if strings.contains(message, part) {
			return true
		}
	}
	return false
}

HINTS :: bit_set[Rule]{.Escaping_Memory, .Outlived_Memory, .Busy_Loop}

Cause :: struct {
	path:       string,
	start, end: int,
	message:    string,
}

Finding :: struct {
	rule:       Rule,
	is_hint:    bool,
	start, end: int,
	message:    string,
	causes:     []Cause,
}

Reach :: struct {
	libraries: []string,
	importers: []index.Importers,
}

reach_of :: proc(indexed: ^index.Snapshot, allocator := context.allocator) -> (reach: Reach) {
	if indexed == nil {
		return
	}
	reach.libraries = index.pausing_packages(indexed, allocator)
	reach.importers = make([]index.Importers, len(reach.libraries), allocator)
	for library, i in reach.libraries {
		reach.importers[i] = index.importers_of(indexed, library, allocator)
	}
	return
}

can_reach :: proc(reach: Reach, directory: string) -> bool {
	for importers in reach.importers {
		if index.is_importer(importers, directory) {
			return true
		}
	}
	return false
}

is_library :: proc(reach: Reach, directory: string) -> bool {
	return slice.contains(reach.libraries, directory)
}

@(private)
Procedure :: struct {
	file:       syntax.File_Id,
	path:       string,
	directory:  string,
	name:       string,
	start, end: int,
	has_body:   bool,
	is_pause:   bool,
}

@(private)
Procedure_Key :: struct {
	file:  syntax.File_Id,
	start: int,
}

@(private)
Pause :: struct {
	path:       string,
	start, end: int,
	inside:     string,
	next:       ^Pause,
}

@(private)
Summary :: struct {
	is_pause_known: bool,
	is_asked:       bool,
	pause:          ^Pause,
	is_flow_known:  bool,
	used:           [MAX_PARAMETERS]^Pause,
}

@(private)
MAX_PARAMETERS :: 64

Knowledge :: struct {
	bodies: map[Procedure_Key]^Body,
}

@(private)
Analysis :: struct {
	using knowledge: ^Knowledge,
	session:         ^sema.Session,
	reach:           Reach,
	summaries:       map[Procedure_Key]^Summary,
	tentative:       [dynamic]Procedure_Key,
	depth:           int,
	started:         map[Procedure_Key]bool,
	findings:        [dynamic]Finding,
}

find :: proc(session: ^sema.Session, file: ^syntax.File, reach: Reach, start := 0, end := max(int), knowledge: ^Knowledge = nil) -> []Finding {
	directory := directory_of(file.path)
	if len(reach.libraries) == 0 || is_library(reach, directory) || !can_reach(reach, directory) {
		return nil
	}
	only_here: Knowledge
	known := knowledge if knowledge != nil else &only_here
	if known.bodies == nil {
		known.bodies = make(map[Procedure_Key]^Body)
	}
	analysis := Analysis {
		knowledge = known,
		session   = session,
		reach     = reach,
		summaries = make(map[Procedure_Key]^Summary),
		tentative = make([dynamic]Procedure_Key),
		started   = make(map[Procedure_Key]bool),
		findings  = make([dynamic]Finding),
	}
	first, last := declarations_around(file, start, end)
	written := procedures_in(&analysis, file, first, last)
	is_resolved := false
	for procedure in written {
		key := key_of(procedure.procedure)
		body := analysis.bodies[key]
		if body == nil {
			if !is_resolved && !sema.resolve_between(session, file, first, last) {
				return nil
			}
			is_resolved = true
			body = read_body(&analysis, file, procedure.literal, procedure.procedure)
			analysis.bodies[key] = body
		}
		body.procedure = procedure.procedure
		for call in body.calls {
			if call.role == .Start && call.given.has_body {
				analysis.started[key_of(call.given)] = true
			}
		}
	}
	for procedure in written {
		inspect(&analysis, analysis.bodies[key_of(procedure.procedure)])
	}
	slice.sort_by(analysis.findings[:], proc(a, b: Finding) -> bool {
		return a.start < b.start || a.start == b.start && a.rule < b.rule
	})
	return analysis.findings[:]
}

@(private = "file")
declarations_around :: proc(file: ^syntax.File, start, end: int) -> (first, last: int) {
	first, last = start, end
	for declaration in syntax.tree(file).decls {
		declaration_start, declaration_end := syntax.extent_of(declaration)
		if declaration_start <= end && start <= declaration_end {
			first, last = min(first, declaration_start), max(last, declaration_end)
		}
	}
	return
}

@(private)
key_of :: proc(procedure: Procedure) -> Procedure_Key {
	return {procedure.file, procedure.start}
}

@(private = "file")
Written :: struct {
	procedure: Procedure,
	literal:   ^ast.Proc_Lit,
}

@(private = "file")
procedures_in :: proc(analysis: ^Analysis, file: ^syntax.File, start, end: int) -> []Written {
	Search :: struct {
		file:       ^syntax.File,
		start, end: int,
		names:      map[^ast.Node]string,
		found:      [dynamic]Written,
	}
	search := Search{file, start, end, make(map[^ast.Node]string), make([dynamic]Written)}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				return nil
			}
			first, last := syntax.extent_of(node)
			if last < search.start || search.end < first {
				return nil
			}
			#partial switch value in node.derived {
			case ^ast.Value_Decl:
				for given, i in value.values {
					if i < len(value.names) {
						search.names[given] = syntax.source_of(search.file, value.names[i])
					}
				}
			case ^ast.Proc_Lit:
				if value.body != nil {
					append(&search.found, Written{procedure_at(search.file, value, search.names[value]), value})
				}
			}
			return visitor
		},
	}
	bodies := sema.bodies_in(analysis.session, file)
	errors := syntax.errors(file)
	declarations := syntax.tree(file).decls[:]
	for declaration, i in declarations {
		_, last := syntax.extent_of(declaration)
		first, _ := syntax.extent_of(declaration)
		next := len(file.text)
		if i + 1 < len(declarations) {
			next, _ = syntax.extent_of(declarations[i + 1])
		}
		if !has_error(errors, first, max(last, next)) {
			syntax.walk_with_bodies(&visitor, file, declaration, bodies)
		}
	}
	return search.found[:]
}

@(private = "file")
has_error :: proc(errors: []syntax.Error, start, end: int) -> bool {
	for error in errors {
		if start <= error.offset && error.offset <= end {
			return true
		}
	}
	return false
}

@(private)
procedure_at :: proc(file: ^syntax.File, literal: ^ast.Proc_Lit, name: string) -> Procedure {
	return {
		file      = file.id,
		path      = file.path,
		directory = directory_of(file.path),
		name      = name,
		start     = literal.pos.offset,
		end       = literal.end.offset,
		has_body  = literal.body != nil,
	}
}

@(private)
body_for :: proc(analysis: ^Analysis, procedure: Procedure) -> ^Body {
	key := key_of(procedure)
	if body, is_known := analysis.bodies[key]; is_known {
		return body
	}
	analysis.bodies[key] = nil
	file := snapshot.hold_file(analysis.session.files, procedure.path)
	if file == nil || file.id != procedure.file || !sema.resolve_between(analysis.session, file, procedure.start, procedure.end) {
		return nil
	}
	for node in sema.path_in(analysis.session, file, procedure.start) {
		literal := node.derived.(^ast.Proc_Lit) or_continue
		if literal.pos.offset == procedure.start {
			analysis.bodies[key] = read_body(analysis, file, literal, procedure)
			break
		}
	}
	return analysis.bodies[key]
}

@(private)
summary_of :: proc(analysis: ^Analysis, procedure: Procedure) -> ^Summary {
	key := key_of(procedure)
	if summary, is_known := analysis.summaries[key]; is_known {
		return summary
	}
	summary := new(Summary)
	analysis.summaries[key] = summary
	return summary
}

@(private = "file", rodata)
THE_PAUSE := Pause{}

@(private)
pause_in :: proc(analysis: ^Analysis, procedure: Procedure) -> ^Pause {
	if procedure.is_pause {
		return &THE_PAUSE
	}
	if !procedure.has_body || !can_reach(analysis.reach, procedure.directory) {
		return nil
	}
	summary := summary_of(analysis, procedure)
	if summary.is_pause_known || summary.is_asked {
		return summary.pause
	}
	summary.is_asked = true
	analysis.depth += 1
	if body := body_for(analysis, procedure); body != nil {
		for call in body.calls {
			if pause := pause_of(analysis, body, call); pause != nil {
				summary.pause = pause
				break
			}
		}
	}
	analysis.depth -= 1
	summary.is_asked = false
	summary.is_pause_known = true
	if summary.pause == nil && analysis.depth > 0 {
		append(&analysis.tentative, key_of(procedure))
	}
	if analysis.depth == 0 {
		if summary.pause != nil {
			for key in analysis.tentative {
				analysis.summaries[key].is_pause_known = false
			}
		}
		clear(&analysis.tentative)
	}
	return summary.pause
}

@(private)
pause_of :: proc(analysis: ^Analysis, body: ^Body, call: ^Call) -> ^Pause {
	if len(call.callees) == 0 {
		return nil
	}
	next: ^Pause
	for callee, i in call.callees {
		inner := pause_in(analysis, callee)
		if inner == nil {
			return nil
		}
		if i == 0 && !callee.is_pause && !is_library(analysis.reach, callee.directory) {
			next = inner
		}
	}
	pause := new(Pause)
	pause^ = {body.procedure.path, call.start, call.end, body.procedure.name, next}
	return pause
}

@(private)
use_after_pause :: proc(analysis: ^Analysis, procedure: Procedure, parameter: int) -> ^Pause {
	if parameter < 0 || parameter >= MAX_PARAMETERS || !procedure.has_body || is_library(analysis.reach, procedure.directory) || !can_reach(analysis.reach, procedure.directory) {
		return nil
	}
	summary := summary_of(analysis, procedure)
	if !summary.is_flow_known {
		summary.is_flow_known = true
		if body := body_for(analysis, procedure); body != nil {
			follow(analysis, body, summary, false)
		}
	}
	if summary.used[parameter] == nil || pause_in(analysis, procedure) == nil {
		return nil
	}
	return summary.used[parameter]
}
