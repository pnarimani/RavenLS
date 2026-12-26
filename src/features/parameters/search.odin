package parameters

import "../../refactor"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private)
Site :: struct {
	path:   string,
	offset: int,
}

@(private = "file")
Carrier :: struct {
	using place: sema.Target,
	name:        string,
	is_ours:     bool,
}

@(private)
Refactoring :: struct {
	using plan:    refactor.Plan,
	subject:       usages.Subject,
	variants:      [dynamic]Site,
	calls:         [dynamic]Site,
	carriers:      [dynamic]Carrier,
	groups:        [dynamic]sema.Target,
	found:         map[sema.Target]bool,
	visiting:      ^usages.Subject,
	is_in_alias:   bool,
	noted:         [dynamic]Noted_Call,
	signature:     []Parameter,
	has_omissions: bool,
	only:          ^syntax.File,
	renamed_at:    int,
	has_skipped:   bool,
	added_lines:   int,
	walked:        map[syntax.File_Id]File_Work,
}

@(private)
gather :: proc(r: ^Refactoring) -> (ok: bool) {
	search := r.search
	r.variants = make([dynamic]Site)
	r.calls = make([dynamic]Site)
	r.carriers = make([dynamic]Carrier)
	r.groups = make([dynamic]sema.Target)
	r.found = make(map[sema.Target]bool)
	r.noted = make([dynamic]Noted_Call)
	subjects := make([dynamic]usages.Subject)
	append(&subjects, r.subject)
	for i := 0; i < len(subjects); i += 1 {
		r.visiting = &subjects[i] if i > 0 else nil
		r.is_in_alias = i == 0 || r.carriers[i - 1].is_ours
		visited := subjects[i]
		if r.only != nil {
			usages.visit_in_file(search, &visited, r.only, r, collect)
		} else if !usages.visit(search, &visited, r, collect) {
			return false
		}
		if r.reason != "" {
			return false
		}
		for r.reason == "" && len(subjects) - 1 < len(r.carriers) {
			carrier := r.carriers[len(subjects) - 1]
			file := usages.file_at(search, carrier.path)
			if file == nil {
				refactor.refusef(r, "%s cannot be read", carrier.path)
				return false
			}
			subject, is_found := usages.subject_at(search, file, carrier.offset, .Name)
			if !is_found {
				refactor.refusef(r, "the usages of '%s' cannot be found", carrier.name)
				return false
			}
			append(&subjects, subject)
		}
	}
	r.visiting = nil
	if r.only != nil {
		return true
	}
	if !search.is_complete && r.subject.reach != .File {
		refactor.refuse(r, refactor.INCOMPLETE)
		return false
	}
	for &subject in subjects {
		usages.visit_excluded(search, &subject, r, refuse_excluded)
		usages.visit_collections_outside(search, &subject, r, refuse_outside)
		if r.reason != "" {
			return false
		}
	}
	if len(search.unresolved) > 0 {
		place := search.unresolved[0]
		file := usages.file_at(search, place.path)
		refactor.refusef(r, "it is unknown whether '%s' in %s is this one: %s", r.subject.name, refactor.place_of(search, file, place.offset), place.reason)
		return false
	}
	check_syntax(r, subjects[:])
	return r.reason == "" && !request.is_cancelled(search.ctx)
}

@(private = "file")
refuse_excluded :: proc(usage: ^usages.Usage, r: ^Refactoring) {
	refactor.refusef(r, "'%s' is used in %s, in a folder that the project excludes", r.subject.name, refactor.place_of(r.search, usage.file, usage.start))
}

@(private = "file")
refuse_outside :: proc(usage: ^usages.Usage, r: ^Refactoring) {
	refactor.refusef(r, "'%s' is used in %s, in a collection outside of the workspace", r.subject.name, refactor.place_of(r.search, usage.file, usage.start))
}

@(private = "file")
check_syntax :: proc(r: ^Refactoring, subjects: []usages.Subject) {
	checked := make(map[string]bool)
	for &subject in subjects {
		for path in usages.candidates(r.search, &subject, subject.name) {
			if path in checked || request.is_cancelled(r.search.ctx) {
				continue
			}
			checked[path] = true
			file := usages.file_at(r.search, path)
			if file == nil {
				continue
			}
			if errors := usages.syntax_errors(r.search, file); len(errors) > 0 {
				offset := min(errors[0].offset, len(file.text))
				refactor.refusef(r, "a syntax error in %s may hide calls: %s", refactor.place_of(r.search, file, offset), errors[0].message)
				return
			}
			usages.trim(r.search, file)
		}
	}
}

@(private = "file")
collect :: proc(usage: ^usages.Usage, r: ^Refactoring) {
	if r.reason != "" {
		return
	}
	target := sema.Target{usage.file.path, usage.start}
	if target in r.found {
		return
	}
	target.path = strings.clone(target.path)
	is_written := usages.is_subject(usage.session, usage.written, &r.subject)
	#partial switch usage.role {
	case .Declaration:
		if r.visiting != nil && usage.written != nil && usage.written.name == r.visiting.name && slice.contains(r.visiting.declarations, target) {
			r.found[target] = true
			return
		}
		if r.visiting == nil && is_written {
			r.found[target] = true
			append(&r.variants, Site{target.path, target.offset})
			return
		}
		add_carrier(r, usage, {target.path, target.offset})
	case .Group_Member:
		group, is_found := declaring_name(usage.path)
		if !is_found {
			refuse_value(r, usage)
			return
		}
		add_group(r, {target.path, group.pos.offset}, group.name)
	case .Call:
		if is_selector_call(usage.path) {
			refactor.refusef(r, "'%s' is called with '->' in %s", r.subject.name, refactor.place_of(r.search, usage.file, usage.start))
			return
		}
		append(&r.calls, Site{target.path, target.offset})
		r.has_omissions ||= usage.call != nil && len(usage.call.args) < len(r.signature)
	case .Import, .Package_Clause, .Argument_Name, .Field_Name:
		return
	case .Attribute:
		refactor.refusef(r, "an attribute in %s names '%s', so its parameters must not change", refactor.place_of(r.search, usage.file, usage.start), r.subject.name)
		return
	case:
		alias, is_alias := alias_name(usage.path)
		if !is_alias {
			refuse_value(r, usage)
			return
		}
		add_carrier_named(r, {target.path, alias.pos.offset}, alias.name, r.is_in_alias)
	}
	r.found[target] = true
}

@(private = "file")
refuse_value :: proc(r: ^Refactoring, usage: ^usages.Usage) {
	refactor.refusef(r, "'%s' is used as a value in %s, so its type must not change", usage.file.text[usage.start:usage.end], refactor.place_of(r.search, usage.file, usage.start))
}

@(private = "file")
add_carrier :: proc(r: ^Refactoring, usage: ^usages.Usage, place: sema.Target) {
	ident, is_found := declaring_name(usage.path)
	if !is_found || ident.pos.offset != place.offset {
		refuse_value(r, usage)
		return
	}
	r.found[place] = true
	add_carrier_named(r, place, ident.name, r.is_in_alias)
}

@(private = "file")
add_carrier_named :: proc(r: ^Refactoring, place: sema.Target, name: string, is_ours: bool) {
	for carrier in r.carriers {
		if carrier.place == place {
			return
		}
	}
	append(&r.carriers, Carrier{place, strings.clone(name), is_ours})
}

@(private = "file")
add_group :: proc(r: ^Refactoring, place: sema.Target, name: string) {
	if slice.contains(r.groups[:], place) {
		return
	}
	append(&r.groups, place)
	add_carrier_named(r, place, name, false)
}

@(private = "file")
declaring_name :: proc(path: []^ast.Node) -> (name: ^ast.Ident, ok: bool) {
	node := path[len(path) - 1]
	#reverse for parent, i in path[:len(path) - 1] {
		#partial switch holder in parent.derived {
		case ^ast.Value_Decl:
			for value, at in holder.values {
				if value == node && at < len(holder.names) {
					return holder.names[at].derived.(^ast.Ident)
				}
			}
			for declared in holder.names {
				if declared == path[len(path) - 1] {
					return declared.derived.(^ast.Ident)
				}
			}
			return
		case ^ast.Proc_Group, ^ast.Paren_Expr, ^ast.Selector_Expr:
			node = path[i]
		case:
			return
		}
	}
	return
}

@(private = "file")
is_selector_call :: proc(path: []^ast.Node) -> bool {
	#reverse for node in path {
		if _, is_selector_call := node.derived.(^ast.Selector_Call_Expr); is_selector_call {
			return true
		}
		#partial switch _ in node.derived {
		case ^ast.Ident, ^ast.Selector_Expr, ^ast.Paren_Expr, ^ast.Call_Expr:
		case:
			return false
		}
	}
	return false
}

@(private = "file")
alias_name :: proc(path: []^ast.Node) -> (name: ^ast.Ident, ok: bool) {
	node := path[len(path) - 1]
	for i := len(path) - 2; i >= 0; i -= 1 {
		#partial switch parent in path[i].derived {
		case ^ast.Paren_Expr:
		case ^ast.Selector_Expr:
			if parent.field != node {
				return
			}
		case ^ast.Value_Decl:
			if parent.is_mutable || parent.type != nil {
				return
			}
			for value, at in parent.values {
				if value == node && at < len(parent.names) {
					return parent.names[at].derived.(^ast.Ident)
				}
			}
			return
		case:
			return
		}
		node = path[i]
	}
	return
}

@(private)
Found_Call :: struct {
	site:        Site,
	path:        []^ast.Node,
	at:          int,
	call:        ^ast.Call_Expr,
	is_known:    bool,
}

@(private)
Found_Declaration :: struct {
	procedure: Procedure,
	path:      []^ast.Node,
	at:        int,
}

@(private)
File_Work :: struct {
	file:         ^syntax.File,
	session:      ^sema.Session,
	calls:        []Found_Call,
	other_calls:  []Found_Call,
	declarations: []Found_Declaration,
}

@(private)
for_each_file :: proc(r: ^Refactoring, data: ^$T, work_on: proc(r: ^Refactoring, work: ^File_Work, data: ^T)) -> (ok: bool) {
	paths := make([dynamic]string)
	for sites in ([][]Site{r.variants[:], r.calls[:]}) {
		for site in sites {
			if !slice.contains(paths[:], site.path) {
				append(&paths, site.path)
			}
		}
	}
	slice.sort(paths[:])
	for path in paths {
		if request.is_cancelled(r.search.ctx) || r.reason != "" {
			return false
		}
		file := usages.file_at(r.search, path)
		if file == nil {
			refactor.refusef(r, "%s cannot be read", path)
			return false
		}
		work, is_found := find_in_file(r, file)
		if !is_found {
			refactor.refusef(r, "the calls in %s could not be read", path)
			return false
		}
		work_on(r, &work, data)
		usages.trim(r.search, file)
	}
	return r.reason == ""
}

@(private)
find_in_file :: proc(r: ^Refactoring, file: ^syntax.File) -> (work: File_Work, ok: bool) {
	if known, is_walked := r.walked[file.id]; is_walked {
		known.session = usages.session_for(r.search, file)
		return known, true
	}
	work, ok = walk_file(r, file)
	if ok {
		r.walked[file.id] = work
	}
	return
}

@(private = "file")
walk_file :: proc(r: ^Refactoring, file: ^syntax.File) -> (work: File_Work, ok: bool) {
	Search :: struct {
		wanted:       map[int]Site,
		declared:     map[int]bool,
		stack:        [dynamic]^ast.Node,
		calls:        [dynamic]Found_Call,
		other_calls:  [dynamic]Found_Call,
		takes_others: bool,
		declarations: [dynamic]Found_Declaration,
	}
	search := Search {
		wanted       = make(map[int]Site),
		declared     = make(map[int]bool),
		stack        = make([dynamic]^ast.Node),
		calls        = make([dynamic]Found_Call),
		other_calls  = make([dynamic]Found_Call),
		takes_others = r.only != nil,
		declarations = make([dynamic]Found_Declaration),
	}
	wanted_declarations := 0
	for site in r.calls {
		if site.path == file.path {
			search.wanted[site.offset] = site
		}
	}
	for site in r.variants {
		if site.path == file.path {
			search.declared[site.offset] = true
			wanted_declarations += 1
		}
	}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				pop(&search.stack)
				return nil
			}
			append(&search.stack, node)
			if call, is_call := node.derived.(^ast.Call_Expr); is_call && search.takes_others {
				at := len(search.stack) - 1
				append(&search.other_calls, Found_Call{path = slice.clone(search.stack[:]), at = at, call = call})
			}
			ident, is_ident := node.derived.(^ast.Ident)
			if !is_ident {
				return visitor
			}
			if site, is_wanted := search.wanted[ident.pos.offset]; is_wanted {
				if at, is_call := call_of(search.stack[:]); is_call {
					call := search.stack[at].derived.(^ast.Call_Expr)
					append(&search.calls, Found_Call{site, slice.clone(search.stack[:at + 1]), at, call, false})
				}
			}
			if ident.pos.offset in search.declared && len(search.stack) > 1 {
				parent := len(search.stack) - 2
				if declaration, is_value := search.stack[parent].derived.(^ast.Value_Decl); is_value {
					for name, i in declaration.names {
						if name != node || i >= len(declaration.values) {
							continue
						}
						literal := ast.unparen_expr(declaration.values[i]).derived.(^ast.Proc_Lit) or_continue
						procedure := Procedure{declaration, literal, ident, parameters_of(literal)}
						append(&search.declarations, Found_Declaration{procedure, slice.clone(search.stack[:parent + 1]), parent})
					}
				}
			}
			return visitor
		},
	}
	for declaration in syntax.tree(file).decls {
		syntax.walk_with_bodies(&visitor, file, declaration, syntax.PARSE_AGAIN)
	}
	work = {file, usages.session_for(r.search, file), search.calls[:], search.other_calls[:], search.declarations[:]}
	if len(search.declarations) != wanted_declarations {
		refactor.refusef(r, "another variant of '%s' is not written out as a procedure, in %s", r.subject.name, refactor.place_of(r.search, file, unwritten_variant(r, file, search.declarations[:])))
		return work, false
	}
	return work, len(search.calls) == len(search.wanted)
}

@(private = "file")
unwritten_variant :: proc(r: ^Refactoring, file: ^syntax.File, written: []Found_Declaration) -> int {
	next: for site in r.variants {
		if site.path != file.path {
			continue
		}
		for declaration in written {
			if declaration.procedure.name.pos.offset == site.offset {
				continue next
			}
		}
		return site.offset
	}
	return 0
}

@(private = "file")
call_of :: proc(stack: []^ast.Node) -> (at: int, ok: bool) {
	node := stack[len(stack) - 1]
	#reverse for parent, i in stack[:len(stack) - 1] {
		#partial switch holder in parent.derived {
		case ^ast.Call_Expr:
			return i, holder.expr == node
		case ^ast.Paren_Expr:
		case ^ast.Selector_Expr:
			if holder.field != node {
				return
			}
		case:
			return
		}
		node = parent
	}
	return
}

@(private)
scan_of :: proc(work: ^File_Work, call: Found_Call, scans: ^map[^ast.Node]^refactor.Scan) -> ^refactor.Scan {
	declaration, is_declared := refactor.declaration_at(work.file, call.call.pos.offset)
	if !is_declared {
		return nil
	}
	if found, is_known := scans[declaration]; is_known {
		return found
	}
	found, _ := refactor.scan(work.session, work.file, call.call.pos.offset)
	scans[declaration] = found
	return found
}

@(private)
is_received_as_text :: proc(r: ^Refactoring, work: ^File_Work, call: Found_Call) -> bool {
	callee := refactor.receives_code(work.session, work.file, call.path) or_return
	refuse_declaration(r, work, call.call.pos.offset, received_reason(callee))
	return true
}

@(private)
refuse_declaration :: proc(r: ^Refactoring, work: ^File_Work, offset: int, reason: string) {
	refactor.refuse(r, fmt.aprintf("%s, in %s", reason, refactor.place_of(r.search, work.file, offset)))
}
