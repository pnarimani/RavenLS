package completion

import "../../cancellation"
import "../../index"
import "../../lsp"
import "../../request"
import "../../sema"
import "../../workspace"
import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
MAX_METHODS :: 100

@(private = "file")
MAX_CHECKS :: 300

@(private = "file")
TYPED_TO_LOOK_FAR :: 2

@(private = "file")
AFTER_ALL_MEMBERS :: -8 * index.CLASS

@(private = "file")
SPECIFIC :: 40_000

@(private = "file")
UNWANTED :: 80_000

@(private = "file")
Tier :: enum i32 {
	Other,
	Core,
	Workspace,
	Imported,
	Home,
	Popular,
	Current,
	Declaring,
}

@(private = "file")
TIER :: 1_000

@(private = "file")
Method :: struct {
	declaration: ^index.Declaration,
	adjustment:  index.Adjustment,
	required:    []string,
	is_known:    bool,
	is_checked:  bool,
	score:       i32,
	order:       i32,
}

@(private = "file")
Homes :: struct {
	declaring: string,
	known:     [3]string,
}

@(private = "file")
Receiver :: struct {
	using analysis: sema.Receiver,
	start, end:     int,
	current:        string,
	runtime:        string,
	builtin:        string,
	intrinsics:     string,
	homes:          Homes,
	popular:        []string,
}

@(private)
offer_methods :: proc(c: ^Completer, expression: ^ast.Expr) {
	if c.slot != .Member || !can_hold_a_call(c, expression) || c.ctx.client.keeps_text && is_followed_by(c, "(") || !is_index_ready(c) {
		return
	}
	receiver: Receiver
	receiver.start, receiver.end = expression.pos.offset, expression.end.offset
	receiver.analysis = sema.receiver_between(c.session, c.ctx.file, receiver.start, receiver.end) or_else {}
	if receiver.form == "" || !receiver.in_body {
		return
	}
	find_visible_names(c)
	find_imports(c)
	receiver.current = workspace.directory_of(c.ctx.file.path)
	receiver.runtime = directory_of_library(c, "base:runtime")
	receiver.builtin = directory_of_library(c, "base:builtin")
	receiver.intrinsics = directory_of_library(c, "base:intrinsics")
	receiver.homes = homes_of(c, receiver.form)
	receiver.popular = popular_names(receiver.form)

	methods := make([dynamic]Method, context.temp_allocator)
	seen := make(map[Declared]bool, context.temp_allocator)
	collect_matches(c, &receiver, receiver.form, &methods, &seen)
	if is_untyped_string(&receiver) {
		collect_matches(c, &receiver, "cstring", &methods, &seen)
	}
	collect_builtins(c, &receiver, &methods)
	slice.sort_by(methods[:], proc(a, b: Method) -> bool {
		if a.score != b.score {
			return a.score > b.score
		}
		if a.order != b.order {
			return a.order < b.order
		}
		if a.declaration.name != b.declaration.name {
			return a.declaration.name < b.declaration.name
		}
		return a.declaration.path < b.declaration.path
	})
	offer_best(c, &receiver, methods[:])
}

@(private = "file")
Declared :: struct {
	path:   string,
	offset: int,
}

@(private = "file")
can_hold_a_call :: proc(c: ^Completer, expression: ^ast.Expr) -> bool {
	#partial switch c.purpose {
	case .Type, .Definition, .Procedure_Name, .Struct_Field, .Parameter, .Attribute:
		return false
	}
	return !is_address_taken(c, expression.pos.offset) && !is_assigned_to(c.text[c.end:])
}

@(private = "file")
is_address_taken :: proc(c: ^Completer, start: int) -> bool {
	#reverse for lexeme, i in c.lexemes {
		if lexeme.start < start {
			return lexeme.kind == .And && !ends_operand(&c.code, i - 1)
		}
	}
	return false
}

@(private = "file")
is_assigned_to :: proc(rest: string) -> bool {
	written := strings.trim_left(rest, " \t")
	if strings.has_prefix(written, "=") {
		return !strings.has_prefix(written, "==")
	}
	for operator in ([]string{"+=", "-=", "*=", "/=", "%=", "%%=", "|=", "&=", "~=", "&~=", "<<=", ">>=", "&&=", "||="}) {
		if strings.has_prefix(written, operator) {
			return true
		}
	}
	return false
}

@(private = "file")
directory_of_library :: proc(c: ^Completer, path: string) -> string {
	directory, _ := workspace.resolve_import(c.ctx.view.settings, "", path, context.temp_allocator)
	return directory
}

@(private = "file")
is_untyped_string :: proc(receiver: ^Receiver) -> bool {
	return receiver.operand.mode == .Constant && receiver.form == "string" && receiver.operand.type != receiver.type
}

@(private = "file")
homes_of :: proc(c: ^Completer, form: string) -> (homes: Homes) {
	element := form
	for {
		if strings.has_prefix(element, "^") {
			element = element[1:]
		} else if strings.has_prefix(element, "[^]") {
			element = element[3:]
		} else if strings.has_prefix(element, "[") {
			element = element[strings.index_byte(element, ']') + 1:]
		} else {
			break
		}
	}
	if strings.has_prefix(element, `"`) {
		homes.declaring = element[1:strings.index_byte(element[1:], '"') + 1]
	}
	for path, i in home_paths(strings.trim_left(form, "^"), element) {
		if path != "" {
			homes.known[i] = directory_of_library(c, path)
		}
	}
	return
}

@(private = "file")
home_paths :: proc(form, element: string) -> [3]string {
	switch {
	case form == "string" || form == "cstring" || form == "string16" || form == "cstring16":
		return {"core:strings", "core:strconv", "core:unicode/utf8"}
	case form == "rune":
		return {"core:unicode", "core:unicode/utf8", ""}
	case strings.has_prefix(form, "map["):
		return {"core:slice", "", ""}
	case strings.has_prefix(form, "matrix["):
		return {"core:math/linalg", "", ""}
	case strings.has_prefix(form, "[") && element == "u8":
		return {"core:bytes", "core:slice", ""}
	case strings.has_prefix(form, "[") && !strings.has_prefix(form, "[]") && !strings.has_prefix(form, "[dynamic") && is_float(element):
		return {"core:math/linalg", "core:slice", ""}
	case strings.has_prefix(form, "["):
		return {"core:slice", "", ""}
	case is_float(form):
		return {"core:math", "", ""}
	case strings.has_prefix(form, "complex") || strings.has_prefix(form, "quaternion"):
		return {"core:math/cmplx", "core:math/linalg", ""}
	case is_scalar(form) && form != "bool":
		return {"core:math", "core:math/bits", ""}
	}
	return {}
}

@(private = "file")
is_float :: proc(name: string) -> bool {
	return name == "f16" || name == "f32" || name == "f64"
}

@(private = "file")
collect_matches :: proc(c: ^Completer, receiver: ^Receiver, form: string, methods: ^[dynamic]Method, seen: ^map[Declared]bool) {
	query := index.Receiver_Query{type = form, from = c.ctx.file.path, pattern = &c.pattern}
	for &match in index.procedures_accepting(c.ctx.view.index, query, &c.ctx.cancellation, context.temp_allocator) {
		declared := Declared{match.path, match.name_start}
		if declared in seen || !is_offerable(c, receiver, &match.declaration) || !can_adjust(receiver, match.adjustment) {
			continue
		}
		seen[declared] = true
		declaration := &match.declaration
		method := Method {
			declaration = declaration,
			adjustment  = match.adjustment,
		}
		method.is_known = is_sure_to_compile(receiver, &match, form)
		tier: Tier
		method.score, method.order, tier = rank_of(c, receiver, &match)
		if tier == .Other && match.pkg.directory != receiver.runtime && !method.is_known && len(c.prefix) < TYPED_TO_LOOK_FAR {
			c.is_incomplete = true
			continue
		}
		append(methods, method)
	}
}

@(private = "file")
is_offerable :: proc(c: ^Completer, receiver: ^Receiver, declaration: ^index.Declaration) -> bool {
	if declaration.flags & {.Test, .Needs_Target_Feature} != {} || declaration.name == "main" {
		return false
	}
	directory := declaration.pkg.directory
	if directory == receiver.current && declaration.name == receiver.inlined {
		return false
	}
	switch directory {
	case receiver.current:
		return true
	case receiver.builtin, receiver.intrinsics:
		return false
	case receiver.runtime:
		return .Builtin in declaration.flags
	}
	return !strings.contains(declaration.pkg.import_path, "/_") && is_importable(c, &declaration.pkg)
}

@(private = "file")
can_adjust :: proc(receiver: ^Receiver, adjustment: index.Adjustment) -> bool {
	#partial switch adjustment {
	case .Address:
		return receiver.can_address
	case .Slice:
		base := sema.base_type(receiver.type)
		if base == nil {
			return false
		}
		#partial switch variant in base.variant {
		case sema.Array, sema.Fixed_Dynamic_Array:
			return receiver.can_slice
		}
	}
	return true
}

@(private = "file")
is_sure_to_compile :: proc(receiver: ^Receiver, match: ^index.Receiver_Match, form: string) -> bool {
	if match.kind != .Procedure || match.fit != .Exact || match.flags & {.Generic, .Conditional} != {} || receiver.is_local || !receiver.has_context {
		return false
	}
	accepts := match.accepts
	switch match.adjustment {
	case .None:
		return accepts == form
	case .Address:
		return len(accepts) == len(form) + 1 && accepts[0] == '^' && accepts[1:] == form
	case .Dereference:
		return len(form) == len(accepts) + 1 && form[0] == '^' && form[1:] == accepts
	case .Slice:
		value := strings.trim_prefix(form, "^")
		return strings.has_prefix(accepts, "[]") && strings.has_prefix(value, "[") && accepts[2:] == value[strings.index_byte(value, ']') + 1:]
	}
	return false
}

@(private = "file")
rank_of :: proc(c: ^Completer, receiver: ^Receiver, match: ^index.Receiver_Match) -> (score, order: i32, tier: Tier) {
	pkg := &match.pkg
	is_loose := match.fit == .Anything || match.fit == .Converted || strings.trim_left(match.accepts, "^") == index.ANYTHING
	is_loose ||= match.adjustment == .Dereference && is_scalar(strings.trim_left(receiver.form, "^"))
	place: i32
	tier, place = tier_of(c, receiver, &match.declaration)
	score = i32(tier) * TIER - place
	position, is_popular := position_of(receiver, &match.declaration)
	if !is_loose || is_popular && match.name == "free" {
		score += SPECIFIC
		if is_popular {
			if tier == .Declaring {
				score += TIER / 2 - position
			} else if tier != .Current {
				score = SPECIFIC + i32(Tier.Popular) * TIER - position * 4 - place
			}
		}
	}
	if match.adjustment != .None {
		score -= 2
	}
	if match.fit != .Exact {
		score -= 1
	}
	if match.is_grouped {
		score -= UNWANTED if pkg.directory == receiver.runtime else 3 * TIER / 4
	}
	if .Conditional in match.flags {
		score -= 20
	}
	if strings.has_prefix(match.name, "_") || strings.has_prefix(match.name, "non_zero_") || strings.has_prefix(match.name, "inf_") || strings.has_prefix(match.name, "nan_") || strings.has_suffix(match.name, "_proc") {
		score -= TIER
	}
	if .Deprecated in match.flags || pkg.directory != receiver.current && index.is_rarely_imported(pkg^) {
		score -= UNWANTED
	}
	if tier != .Current {
		order = folders_of(pkg)
	}
	return
}

@(private = "file")
tier_of :: proc(c: ^Completer, receiver: ^Receiver, declaration: ^index.Declaration) -> (tier: Tier, place: i32) {
	directory := declaration.pkg.directory
	switch {
	case directory == receiver.homes.declaring:
		return .Declaring, 0
	case directory == receiver.current:
		return .Current, 0
	}
	for home, i in receiver.homes.known {
		if home == directory {
			return .Home, i32(i)
		}
	}
	switch {
	case directory in c.imports.known:
		return .Imported, 0
	case declaration.pkg.is_in_workspace:
		return .Workspace, 0
	case strings.has_prefix(declaration.pkg.import_path, "core:") && !strings.has_prefix(declaration.pkg.import_path, "core:sys/"):
		return .Core, 0
	}
	return .Other, 0
}

@(private = "file")
position_of :: proc(receiver: ^Receiver, declaration: ^index.Declaration) -> (position: i32, is_popular: bool) {
	directory := declaration.pkg.directory
	if directory != receiver.runtime && directory != receiver.homes.declaring && !slice.contains(receiver.homes.known[:], directory) {
		return
	}
	found := slice.linear_search(receiver.popular, declaration.name) or_return
	return i32(found), true
}

@(private = "file")
folders_of :: proc(pkg: ^index.Package) -> i32 {
	if pkg.is_in_workspace {
		return i32(strings.count(pkg.directory, "/"))
	}
	return i32(strings.count(pkg.import_path, "/")) + (100 if strings.has_prefix(pkg.import_path, "core:") else 200)
}

@(private = "file")
BUILTINS := [][]string{{"len"}, {"cap"}, {"abs"}, {"min", "b"}, {"max", "b"}, {"clamp", "minimum", "maximum"}, {"raw_data"}, {"real"}, {"imag"}, {"conj"}}

@(private = "file")
collect_builtins :: proc(c: ^Completer, receiver: ^Receiver, methods: ^[dynamic]Method) {
	declarations: []index.Declaration
	for builtin in BUILTINS {
		name := builtin[0]
		if _, is_match := score_of(c, name); !is_match || !takes_builtin(receiver, name) {
			continue
		}
		if declarations == nil {
			declarations = index.declarations_in_package(c.ctx.view.index, receiver.builtin, context.temp_allocator)
		}
		for &declaration in declarations {
			if declaration.name == name && declaration.kind == .Procedure {
				position, is_popular := slice.linear_search(receiver.popular, name)
				tier := Tier.Popular if is_popular else Tier.Home
				append(methods, Method{declaration = &declaration, required = builtin[1:], is_known = true, score = SPECIFIC + i32(tier) * TIER - i32(position) * 4})
				break
			}
		}
	}
}

@(private = "file")
takes_builtin :: proc(receiver: ^Receiver, name: string) -> bool {
	type := receiver.type
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	pointed: ^sema.Type
	if pointer, is_pointer := base.variant.(sema.Pointer); is_pointer {
		pointed = sema.base_type(pointer.element)
	}
	switch name {
	case "len":
		return has_length(base) || pointed != nil && has_length(pointed)
	case "cap":
		return has_capacity(base) || pointed != nil && has_capacity(pointed)
	case "raw_data":
		#partial switch variant in base.variant {
		case sema.Slice, sema.Dynamic_Array:
			return true
		case sema.Basic:
			return variant.kind == .String || variant.kind == .String16
		}
		if pointed != nil {
			#partial switch variant in pointed.variant {
			case sema.Array, sema.Fixed_Dynamic_Array:
				return true
			}
		}
		return false
	}
	basic, is_basic := base.variant.(sema.Basic)
	if !is_basic {
		return false
	}
	switch name {
	case "abs":
		return basic.families & {.Integer, .Rune, .Float, .Complex, .Quaternion} != {}
	case "min", "max", "clamp":
		return basic.families & {.Integer, .Rune, .Float} != {}
	}
	return basic.families & {.Complex, .Quaternion} != {}
}

@(private = "file")
has_length :: proc(type: ^sema.Type) -> bool {
	#partial switch variant in type.variant {
	case sema.Slice, sema.Soa:
		return true
	case sema.Basic:
		return .String in variant.families
	}
	return has_capacity(type)
}

@(private = "file")
has_capacity :: proc(type: ^sema.Type) -> bool {
	#partial switch variant in type.variant {
	case sema.Array, sema.Enumerated_Array, sema.Dynamic_Array, sema.Fixed_Dynamic_Array, sema.Map:
		return true
	}
	return false
}

@(private = "file")
offer_best :: proc(c: ^Completer, receiver: ^Receiver, methods: []Method) {
	offered, checked := 0, 0
	for &method in methods {
		if offered == MAX_METHODS || checked == MAX_CHECKS || cancellation.is_cancelled(&c.ctx.cancellation) {
			c.is_incomplete = true
			return
		}
		declaration := method.declaration
		required := method.required
		if !method.is_known {
			checked += 1
			takes_more, ok: bool
			required, takes_more, ok = sema.takes_receiver(c.session, receiver.analysis, declaration.pkg.directory, declaration.name, method.adjustment)
			if !ok {
				continue
			}
			if declaration.kind == .Procedure_Group && len(required) == 1 && required[0] == "" {
				required = {""}
			}
		} else if required == nil && declaration.kind == .Procedure {
			required = required_after_first(declaration.signature)
		}
		offer_method(c, receiver, &method, required)
		offered += 1
	}
}

@(private = "file")
offer_method :: proc(c: ^Completer, receiver: ^Receiver, method: ^Method, required: []string) {
	declaration := method.declaration
	candidate := Candidate {
		label       = declaration.name,
		kind        = .Function,
		declaration = declaration,
		detail      = declaration.pkg.name,
		order       = method.order,
	}
	qualifier: string
	if directory := declaration.pkg.directory; directory == receiver.current || directory == receiver.runtime || directory == receiver.builtin {
		if is_shadowed(c, receiver, declaration.name, directory) {
			return
		}
	}
	switch declaration.pkg.directory {
	case receiver.current:
	case receiver.runtime, receiver.builtin:
		candidate.detail = "builtin"
	case:
		access := access_to(c, &declaration.pkg)
		qualifier = strings.concatenate({access.name, "."})
		candidate.needed = access.needed
		candidate.detail = access.source
	}
	edits := make([dynamic]lsp.Text_Edit)
	address := "&" if method.adjustment == .Address else ""
	suffix := "^" if method.adjustment == .Dereference else "[:]" if method.adjustment == .Slice else ""
	append(&edits, edit_of(c, receiver.start, receiver.start, strings.concatenate({qualifier, declaration.name, "(", address})))
	append(&edits, edit_of(c, receiver.end, c.start, suffix))

	rest := strings.trim_left(c.text[c.end:], " \t")
	if strings.has_prefix(rest, "(") {
		inside := strings.trim_left(rest[1:], " \t")
		if strings.has_prefix(inside, ")") {
			candidate.end = len(c.text) - len(inside) + 1
		} else {
			candidate.end = len(c.text) - len(rest) + 1
			candidate.insert = ", "
		}
	}
	if candidate.insert == "" {
		if len(required) == 0 {
			candidate.insert = ")"
		} else if c.ctx.client.capabilities.text_document.completion.completion_item.snippets {
			candidate.insert = placeholders(required)
			candidate.snippet = true
		} else {
			candidate.insert = ", )"
		}
	}
	candidate.edits = edits[:]
	offer(c, candidate, AFTER_ALL_MEMBERS + method.score)
}

@(private = "file")
is_shadowed :: proc(c: ^Completer, receiver: ^Receiver, name, directory: string) -> bool {
	symbol := find_visible(c, name)
	if symbol == nil || symbol.scope != nil && symbol.scope.kind != .File {
		return symbol != nil
	}
	return directory != receiver.current && symbol.package_ != nil && symbol.package_.directory == receiver.current
}

@(private = "file")
edit_of :: proc(c: ^Completer, start, end: int, text: string) -> lsp.Text_Edit {
	return {request.range_of(c.ctx, c.ctx.file, start, end), text}
}

@(private = "file")
placeholders :: proc(names: []string) -> string {
	b := strings.builder_make()
	for name, i in names {
		strings.write_string(&b, ", ")
		if name == "" {
			strings.write_byte(&b, '$')
			strings.write_int(&b, i + 1)
		} else {
			strings.write_string(&b, "${")
			strings.write_int(&b, i + 1)
			strings.write_byte(&b, ':')
			strings.write_string(&b, name)
			strings.write_byte(&b, '}')
		}
	}
	strings.write_string(&b, ")$0")
	return strings.to_string(b)
}

@(private = "file")
required_after_first :: proc(signature: string) -> []string {
	names, _ := required_parameters(signature)
	open := strings.index_byte(signature, '(')
	if open < 0 || len(names) == 0 {
		return nil
	}
	first, _, _ := strings.partition(signature[open + 1:], ":")
	first, _, _ = strings.partition(first, ",")
	first = strings.trim_space(first)
	if word := strings.last_index_byte(first, ' '); word >= 0 {
		first = first[word + 1:]
	}
	return names[1:] if names[0] == strings.trim_left(first, "$") else names
}
