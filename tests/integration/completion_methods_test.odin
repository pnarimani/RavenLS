package integration_tests

import "../../src/lsp"
import "../../src/text"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:testing"

@(test)
the_methods_that_people_want_come_first_for_common_types :: proc(t: ^testing.T) {
	cases := []struct {type: string, first: []string} {
		{"string", {"len", "split", "contains", "has_prefix", "has_suffix", "trim_space", "to_lower", "to_upper", "split_lines", "index"}},
		{"int", {"min", "max", "clamp", "abs"}},
		{"[]u8", {"len", "copy", "delete", "clone", "clone", "equal", "equal", "contains", "contains", "index_byte"}},
		{"[dynamic]int", {"allocator", "append", "len", "clear", "pop", "resize", "reserve", "ordered_remove", "unordered_remove", "inject_at"}},
	}
	for c in cases {
		source := fmt.tprintf("package game\n\nmain :: proc() {{\n\tx: %s\n\tx.<|>\n}}\n", c.type)
		client := start_indexed_server(t, source, odin_root = ODIN_ROOT, support = {label_details = true})
		defer stop_server(client)
		expect_first_completions(client, source, c.first)
	}
}

@(test)
builtins_come_before_packages_that_need_an_import :: proc(t: ^testing.T) {
	cases := []struct {body: string, first: []string} {
		{"p: ^Thing\n\tp.fre<|>", {"free"}},
		{"p: ^Thing\n\tp.<|>", {"free"}},
		{"names: Names\n\tnames.app<|>", {"append"}},
		{"scores: Scores\n\tscores.clea<|>", {"clear"}},
		{"object: json.Object\n\tobject.delete_k<|>", {"delete_key"}},
		{"name: string\n\tname.up<|>", {"to_upper"}},
	}
	for c in cases {
		source := testkit.join_source("package game\n\nimport \"core:encoding/json\"\n\nThing :: struct {}\nNames :: distinct [dynamic]string\nScores :: distinct map[string]int\nused :: proc() -> json.Value { return nil }\n\nmain :: proc() {\n\t", c.body, "\n}\n")
		client := start_indexed_server(t, source, odin_root = ODIN_ROOT, support = {label_details = true})
		defer stop_server(client)
		expect_first_completions(client, source, c.first)
	}
}

@(test)
the_members_of_a_builtin_group_come_after_everything_else :: proc(t: ^testing.T) {
	labels := labels_at(t, "package game\n\napply :: proc(x: ^[dynamic]int) {}\n\nmain :: proc() {\n\tx: [dynamic]int\n\tx.ap<|>\n}\n")
	member, is_offered := slice.linear_search(labels, "append_elem")
	other, is_other_offered := slice.linear_search(labels, "apply")
	testing.expectf(t, is_offered && is_other_offered && member > other, "append_elem does not come after apply: %v", labels)
}

@(test)
a_library_procedure_for_any_type_waits_for_its_name_even_with_a_where_clause :: proc(t: ^testing.T) {
	source := "package game\n\nKind :: enum {\n\tA,\n\tB,\n}\n\nmain :: proc() {\n\tk: Kind\n\tk.<|>\n}\n"
	client := start_indexed_server(t, source, odin_root = ODIN_ROOT)
	defer stop_server(client)
	expect_completions(client, source, {"println"}, {"step", "smoothstep", "angle_diff", "angle_lerp"})
	typed, _ := strings.replace(source, "k.<|>", "k.angle_diff<|>", 1, context.temp_allocator)
	other := start_indexed_server(t, typed, odin_root = ODIN_ROOT)
	defer stop_server(other)
	expect_completions(other, typed, {"angle_diff"})
}

@(test)
plain_printing_comes_before_allocating_printing_for_own_types :: proc(t: ^testing.T) {
	source := "package game\n\nThing :: struct {}\n\nmain :: proc() {\n\tthing: Thing\n\tthing.<|>\n}\n"
	labels := labels_at(t, source)
	for name in ([]string{"println", "tprint"}) {
		at, found := slice.linear_search(labels, name)
		after, _ := slice.linear_search(labels, "aprint")
		testing.expectf(t, found && at < after, "%q is not offered before aprint: %v", name, labels)
	}
}

@(test)
every_popular_name_is_near_the_top_for_its_type :: proc(t: ^testing.T) {
	types := []struct {list, type: string} {
		{"STRINGS", "string"},
		{"CSTRINGS", "cstring"},
		{"BYTES", "[]u8"},
		{"SLICES", "[]int"},
		{"DYNAMIC_ARRAYS", "[dynamic]int"},
		{"MAPS", "map[string]int"},
		{"INTEGERS", "int"},
		{"FLOATS", "f32"},
		{"VECTORS", "[3]f32"},
		{"MATRICES", "matrix[4, 4]f32"},
		{"RUNES", "rune"},
		{"BUILDERS", "strings.Builder"},
		{"POINTERS", "^int"},
	}
	for c in types {
		source := fmt.tprintf("package game\n\nimport \"core:strings\"\n\nmain :: proc() {{\n\tused: strings.Builder\n\tx: %s\n\tx.<|>\n}}\n", c.type)
		labels := labels_at(t, source)
		names := popular_list(c.list)
		testing.expectf(t, len(names) > 0, "there is no list %s", c.list)
		for name in names {
			at, found := slice.linear_search(labels, name)
			testing.expectf(t, found && at < len(names) + 15, "%s for %s: %q is at %d", c.list, c.type, name, at if found else -1)
		}
	}
}

@(private = "file")
labels_at :: proc(t: ^testing.T, source: string) -> []string {
	context.allocator = context.temp_allocator
	code, _ := strings.remove(source, "<|>", 1)
	client := testkit.start_indexed_server(t, source, odin_root = ODIN_ROOT)
	defer testkit.stop_server(client)
	params := lsp.Completion_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = testkit.position_in(client, code, strings.index(source, "<|>"))}
	list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
	items := slice.clone(list.items)
	slice.sort_by(items, proc(a, b: lsp.Completion_Item) -> bool {
		return a.sort_text < b.sort_text
	})
	labels := make([]string, len(items))
	for item, i in items {
		labels[i] = strings.clone(item.label)
	}
	return labels
}

@(private = "file")
popular_list :: proc(name: string) -> []string {
	context.allocator = context.temp_allocator
	lists := #load("../../src/features/completion/popular.odin", string)
	for line in strings.split_lines(lists) {
		if strings.has_prefix(line, fmt.tprintf("%s := []string{{", name)) {
			inside := line[strings.index_byte(line, '{') + 1:strings.last_index_byte(line, '}')]
			names := strings.split(inside, ", ")
			for &written in names {
				written = strings.trim(written, `"`)
			}
			return names
		}
	}
	return nil
}

@(test)
values_that_are_no_bit_set_get_no_bit_set_procedures :: proc(t: ^testing.T) {
	for type, i in ([]string{"Thing", "Flags"}) {
		source := fmt.tprintf("package game\n\nThing :: struct {{}}\nColor :: enum {{ Red }}\nFlags :: bit_set[Color]\n\nmain :: proc() {{\n\tx: %s\n\tx.bitset_to<|>\n}}\n", type)
		client := start_indexed_server(t, source, odin_root = ODIN_ROOT)
		defer stop_server(client)
		if i == 0 {
			expect_completions(client, source, nil, {"bitset_to_enum_slice"})
		} else {
			expect_completions(client, source, {"bitset_to_enum_slice"})
		}
	}
}

@(test)
where_clauses_that_ask_intrinsics_are_respected :: proc(t: ^testing.T) {
	source := `
package game

import "base:intrinsics"

FLOAT :: intrinsics.type_is_float
only_floats :: proc(x: $T) where intrinsics.type_is_float(T) {}
floats :: proc(x: $T) where FLOAT(T) {}
float_single :: proc(x: $T) where !intrinsics.type_is_array(T), intrinsics.type_is_float(T) {}
float_array :: proc(x: $T/[$N]$E) where intrinsics.type_is_float(E) {}
float_group :: proc{float_single, float_array}
anything :: proc(x: $T) where size_of(T) > 0 {}
number_elements :: proc(x: $T) where intrinsics.type_is_numeric(intrinsics.type_elem_type(T)) {}
keeps_sets :: proc(x: $T) where intrinsics.type_is_bit_set(intrinsics.type_elem_type(T)) {}

main :: proc() {
	flag: matrix[2, 2]f32
	flag.<|>
}
`
	client := start_indexed_server(t, source, odin_root = ODIN_ROOT)
	defer stop_server(client)
	expect_completions(client, source, {"anything"}, {"only_floats", "floats", "float_group", "number_elements"})
	sets, _ := strings.replace(source, "matrix[2, 2]f32", "bit_set[0 ..< 8]", 1, context.temp_allocator)
	other := start_indexed_server(t, sets, odin_root = ODIN_ROOT)
	defer stop_server(other)
	expect_completions(other, sets, {"keeps_sets"})
}

@(test)
internal_packages_of_the_library_are_left_out :: proc(t: ^testing.T) {
	source := `
package game

main :: proc() {
	mask: u64
	mask.u64<|>
}
`
	client := start_indexed_server(t, source, odin_root = ODIN_ROOT)
	defer stop_server(client)
	expect_completions(client, source, {"add_u64"}, {"u64_eq", "u64_neq"})
}

@(test)
checked_procedures_of_distant_packages_wait_for_their_name :: proc(t: ^testing.T) {
	for typed, i in ([]string{"", "assert_al"}) {
		source := fmt.tprintf("package game\n\nmain :: proc() {{\n\tflag: bool\n\tflag.%s<|>\n}}\n", typed)
		client := start_indexed_server(t, source, odin_root = ODIN_ROOT)
		defer stop_server(client)
		if i == 0 {
			expect_completions(client, source, nil, {"assert_always"})
		} else {
			expect_completions(client, source, {"assert_always"})
		}
	}
}

@(test)
accepted_methods_compile_in_real_code :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	total: Tally
	for name in PROVEN_PACKAGES {
		prove(t, name, &total)
	}
	fmt.printfln("fake methods: %d receivers, %d accepted items checked, %d not checkable, %d failed", total.receivers, total.checked, total.unchecked, total.failed)
	testing.expectf(t, total.checked > 500, "only %d items were checked", total.checked)
	testing.expectf(t, total.failed == 0, "%d accepted items do not compile", total.failed)
}

@(private = "file")
PROVEN_PACKAGES := []string{"core/strings", "core/math/linalg", "core/bytes", "core/slice", "core/path/filepath", "core/container/queue", "core/unicode/utf8", "core/bufio", "core/encoding/json", "core/log", "core/fmt", "core/time", "core/odin/parser", "core/mem", "core/flags"}

@(private = "file")
ODIN_FAILS_TO_COMPILE_PSEUDO_INVERSE :: "Undeclared name: matrix_inverse_generic"

@(private = "file")
MIN_DURATION_HAS_NO_ABSOLUTE :: "from 'abs(MIN_DURATION)' cannot be represented"

@(private = "file")
RECEIVERS_PER_PACKAGE :: 40

@(private = "file")
ITEMS_PER_RECEIVER :: 14

@(private = "file")
Tally :: struct {
	receivers, checked, unchecked, failed: int,
}

@(private = "file")
Source_File :: struct {
	name, code: string,
}

@(private = "file")
Spot :: struct {
	file, line_start: int,
	indent, value:    string,
}

@(private = "file")
Accepted :: struct {
	spot:          Spot,
	label:         string,
	written:       string,
	imports:       []string,
	is_grouped:    bool,
}

@(private = "file")
prove :: proc(t: ^testing.T, name: string, total: ^Tally) {
	directory, _ := os.join_path({ODIN_ROOT, name}, context.allocator)
	files := make([dynamic]Source_File)
	project := make([dynamic]testkit.Project_File)
	for path in workspace.list_package_files(directory, workspace.host_target()) {
		code, _ := os.read_entire_file(path, context.allocator)
		file_name := strings.clone(os.base(path))
		renamed := renamed_package(string(code))
		append(&files, Source_File{file_name, renamed})
		append(&project, testkit.Project_File{path = fmt.aprintf("copy/%s", file_name), source = {text = renamed}})
	}
	options := testkit.with_index(testkit.default_options())
	options.completion_items = {snippets = true, label_details = true}
	client := testkit.start_in_process_server(t, project[:], options, is_open = false)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	package_directory, _ := os.join_path({client.directory, "copy"}, context.allocator)
	if baseline := check(package_directory); baseline != "" {
		fmt.printfln("fake methods: %s is left out, it does not compile on its own:\n%s", name, baseline[:min(len(baseline), 400)])
		return
	}

	accepted := make([dynamic]Accepted)
	for spot, i in spots_of(files[:]) {
		file := files[spot.file]
		path := fmt.aprintf("copy/%s", file.name)
		line := fmt.aprintf("%s%s.\n", spot.indent, spot.value)
		asked := strings.concatenate({file.code[:spot.line_start], line, file.code[spot.line_start:]})
		if path not_in client.documents {
			testkit.open_document(client, path, file.code)
		}
		testkit.change_document(client, path, asked)
		cursor := spot.line_start + len(line) - 1
		params := lsp.Completion_Params {
			text_document = {testkit.uri_in(client, path)},
			position      = testkit.position_in(client, asked, cursor),
		}
		list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
		methods := methods_among(list.items)
		if len(methods) > 0 {
			total.receivers += 1
		}
		step := max(1, (len(methods) - ITEMS_PER_RECEIVER / 2) / (ITEMS_PER_RECEIVER / 2))
		for item, n in methods {
			if n < ITEMS_PER_RECEIVER / 2 || (n - i) % step == 0 {
				append(&accepted, accept(client, spot, item, asked, len(line)))
			}
		}
		testkit.change_document(client, path, file.code)
	}
	verify(t, name, package_directory, files[:], accepted[:], total)
}

@(private = "file")
renamed_package :: proc(code: string) -> string {
	tree := new(ast.File)
	tree.src, tree.fullpath = code, "renamed.odin"
	state := parser.default_parser()
	state.err, state.warn = nil, nil
	parser.parse_file(&state, tree)
	end := tree.pkg_decl.end.offset
	rest := code[tree.pkg_decl.pos.offset:]
	if line_end := strings.index_byte(rest, '\n'); line_end >= 0 {
		end = tree.pkg_decl.pos.offset + len(strings.trim_right_space(rest[:line_end]))
	}
	renamed := strings.concatenate({code[:end], "_copy", code[end:]})
	parent := "core:odin/"
	renamed, _ = strings.replace_all(renamed, `import "../`, strings.concatenate({`import "`, parent}))
	return renamed
}

@(private = "file")
methods_among :: proc(items: []lsp.Completion_Item) -> []lsp.Completion_Item {
	sorted := slice.clone(items)
	slice.sort_by(sorted, proc(a, b: lsp.Completion_Item) -> bool {
		return a.sort_text < b.sort_text
	})
	methods := make([dynamic]lsp.Completion_Item)
	for item in sorted {
		for edit in item.additional_text_edits {
			if !strings.contains(edit.new_text, "import ") {
				append(&methods, item)
				break
			}
		}
	}
	return methods[:]
}

@(private = "file")
accept :: proc(client: ^testkit.Client, spot: Spot, item: lsp.Completion_Item, asked: string, line_length: int) -> (accepted: Accepted) {
	accepted.spot, accepted.label = spot, strings.clone(item.label)
	local := make([dynamic]lsp.Text_Edit)
	imports := make([dynamic]string)
	append(&local, item.text_edit.(lsp.Text_Edit))
	for edit in item.additional_text_edits {
		if strings.contains(edit.new_text, "import ") {
			for part in strings.split_lines(edit.new_text) {
				if strings.has_prefix(part, "import ") {
					append(&imports, strings.clone(part))
				}
			}
		} else {
			append(&local, edit)
		}
	}
	changed, _ := text.apply_edits(asked, local[:], client.encoding)
	added := len(changed) - len(asked)
	written := changed[spot.line_start:][:line_length + added]
	written, accepted.is_grouped = filled(written)
	accepted.is_grouped ||= strings.has_prefix(item.detail, "proc{") || strings.has_prefix(item.detail, "proc {")
	accepted.written = strings.clone(written)
	accepted.imports = imports[:]
	return
}

@(private = "file")
filled :: proc(written: string) -> (result: string, has_unnamed: bool) {
	b := strings.builder_make()
	rest := written
	for len(rest) > 0 {
		at := strings.index_any(rest, "$\\")
		if at < 0 || at + 1 >= len(rest) {
			break
		}
		strings.write_string(&b, rest[:at])
		if rest[at] == '\\' {
			is_escape := strings.index_byte("$}\\", rest[at + 1]) >= 0
			strings.write_string(&b, rest[at + 1:at + 2] if is_escape else rest[at:at + 2])
			rest = rest[at + 2:]
			continue
		}
		if rest[at + 1] == '{' {
			close := strings.index_byte(rest[at:], '}')
			strings.write_string(&b, "{}")
			rest = rest[at + close + 1:]
			continue
		}
		digits := at + 1
		for digits < len(rest) && rest[digits] >= '0' && rest[digits] <= '9' {
			digits += 1
		}
		if digits == at + 1 {
			strings.write_byte(&b, '$')
		} else if rest[at + 1:digits] != "0" {
			strings.write_string(&b, "{}")
			has_unnamed = true
		}
		rest = rest[digits:]
	}
	strings.write_string(&b, rest)
	return strings.to_string(b), has_unnamed
}

@(private = "file")
spots_of :: proc(files: []Source_File) -> []Spot {
	Walk :: struct {
		file:  int,
		code:  string,
		found: [dynamic]Spot,
		seen:  map[string]bool,
	}
	walk := Walk{}
	for file, i in files {
		walk.file, walk.code = i, file.code
		clear(&walk.seen)
		tree := new(ast.File)
		tree.src, tree.fullpath = file.code, file.name
		state := parser.default_parser()
		state.err, state.warn = nil, nil
		parser.parse_file(&state, tree)
		visitor := ast.Visitor{data = &walk, visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			walk := (^Walk)(visitor.data)
			block, is_block := node.derived.(^ast.Block_Stmt)
			if !is_block {
				return visitor
			}
			for statement in block.stmts {
				line_start := strings.last_index_byte(walk.code[:statement.pos.offset], '\n') + 1
				indent := walk.code[line_start:statement.pos.offset]
				if strings.trim_left(indent, "\t") != "" {
					continue
				}
				collect_values(walk.file, walk.code, statement, line_start, indent, &walk.found, &walk.seen)
			}
			return visitor
		}}
		for declaration in tree.decls {
			ast.walk(&visitor, declaration)
		}
	}
	if len(walk.found) <= RECEIVERS_PER_PACKAGE {
		return walk.found[:]
	}
	sampled := make([]Spot, RECEIVERS_PER_PACKAGE)
	for &spot, i in sampled {
		spot = walk.found[i * len(walk.found) / RECEIVERS_PER_PACKAGE]
	}
	return sampled
}

@(private = "file")
collect_values :: proc(file: int, code: string, statement: ^ast.Stmt, line_start: int, indent: string, found: ^[dynamic]Spot, seen: ^map[string]bool) {
	values := make([dynamic]^ast.Expr)
	#partial switch node in statement.derived {
	case ^ast.Assign_Stmt:
		append(&values, ..node.lhs)
		append(&values, ..node.rhs)
	case ^ast.Value_Decl:
		append(&values, ..node.values)
	case ^ast.Expr_Stmt:
		append(&values, node.expr)
	case ^ast.Return_Stmt:
		append(&values, ..node.results)
	}
	for i := 0; i < len(values); i += 1 {
		value := values[i]
		if value == nil {
			continue
		}
		#partial switch node in value.derived {
		case ^ast.Call_Expr:
			append(&values, ..node.args)
		case ^ast.Binary_Expr:
			append(&values, node.left, node.right)
		case ^ast.Selector_Expr:
			append(&values, node.expr)
		case ^ast.Index_Expr:
			append(&values, node.expr, node.index)
		case ^ast.Unary_Expr:
			append(&values, node.expr)
		}
		#partial switch node in value.derived {
		case ^ast.Ident, ^ast.Selector_Expr, ^ast.Index_Expr, ^ast.Call_Expr, ^ast.Deref_Expr, ^ast.Slice_Expr:
			written := code[value.pos.offset:value.end.offset]
			if strings.contains_rune(written, '\n') || written in seen || written == "_" || written == "nil" || written == "true" || written == "false" {
				continue
			}
			seen[written] = true
			append(found, Spot{file, line_start, indent, written})
		}
	}
}

@(private = "file")
check :: proc(directory: string) -> string {
	errors, _ := testkit.run({"odin", "check", directory, "-no-entry-point", "-max-error-count:100000"})
	return errors
}

@(private = "file")
verify :: proc(t: ^testing.T, name, directory: string, files: []Source_File, accepted: []Accepted, total: ^Tally) {
	pending := make([dynamic]Accepted)
	append(&pending, ..accepted)
	for len(pending) > 0 {
		later := make([dynamic]Accepted)
		lines_of := make([]map[int]Accepted, len(files))
		for file, i in files {
			named := make(map[string]string)
			imports := make([dynamic]string)
			for line in strings.split_lines(file.code) {
				if strings.has_prefix(line, "import ") {
					named[name_of_import(line)] = path_of_import(line)
				}
			}
			chosen := make([dynamic]Accepted)
			next: for item in pending {
				if item.spot.file != i {
					continue
				}
				for line in item.imports {
					if path, is_taken := named[name_of_import(line)]; is_taken && path != path_of_import(line) {
						append(&later, item)
						continue next
					}
				}
				for line in item.imports {
					if name_of_import(line) not_in named {
						named[name_of_import(line)] = path_of_import(line)
						append(&imports, line)
					}
				}
				append(&chosen, item)
			}
			slice.stable_sort_by(chosen[:], proc(a, b: Accepted) -> bool {
				return a.spot.line_start < b.spot.line_start
			})
			b := strings.builder_make()
			written, line := 0, 1
			clause := strings.index(file.code, "_copy") - 1
			header := clause + strings.index_byte(file.code[clause:], '\n') + 1
			strings.write_string(&b, file.code[:header])
			line += strings.count(file.code[:header], "\n")
			for added in imports {
				fmt.sbprintln(&b, added)
				line += 1
			}
			written = header
			for item in chosen {
				before := file.code[written:item.spot.line_start]
				strings.write_string(&b, before)
				line += strings.count(before, "\n")
				written = item.spot.line_start
				lines_of[i][line] = item
				strings.write_string(&b, item.written)
				line += strings.count(item.written, "\n")
			}
			strings.write_string(&b, file.code[written:])
			path, _ := os.join_path({directory, file.name}, context.allocator)
			_ = os.write_entire_file(path, strings.to_string(b))
		}
		errors := check(directory)
		failed := make(map[string]bool)
		unclear := make(map[string]bool)
		for report in strings.split_lines(errors) {
			file_number, line, column, message, ok := parse_report(report, files)
			if !ok || strings.has_prefix(report, ODIN_ROOT) {
				if strings.contains(report, " Error: ") && !is_not_about_one_item(report) {
					failed[fmt.aprintf("%s: %s", name, report)] = true
				}
				continue
			}
			item, is_inserted := lines_of[file_number][line]
			if !is_inserted {
				if strings.contains(report, ODIN_FAILS_TO_COMPILE_PSEUDO_INVERSE) {
					continue
				}
				failed[fmt.aprintf("%s: %s", name, report)] = true
				continue
			}
			key := fmt.aprintf("%s: %s -> %s: %s", name, item.spot.value, strings.trim_space(item.written), message)
			switch {
			case is_about_the_statement(message) || is_at_a_filler(item.written, column) || strings.contains(message, MIN_DURATION_HAS_NO_ABSOLUTE):
			case item.is_grouped && strings.contains(item.written, "{}"):
				unclear[fmt.aprintf("%d:%d", file_number, line)] = true
			case strings.contains(item.written, "{}") && is_about_missing_arguments(message):
				unclear[fmt.aprintf("%d:%d", file_number, line)] = true
			case:
				failed[key] = true
			}
		}
		total.checked += len(pending) - len(later) - len(unclear)
		total.unchecked += len(unclear)
		total.failed += len(failed)
		for key in failed {
			testing.expectf(t, false, "%s", key)
		}
		if len(later) == len(pending) {
			testing.expectf(t, false, "%s: %d items could not be placed", name, len(later))
			return
		}
		pending = later
	}
}

@(private = "file")
is_not_about_one_item :: proc(report: string) -> bool {
	for part in ([]string{ODIN_FAILS_TO_COMPILE_PSEUDO_INVERSE, "Compile time panic: Could not find the compiled", "Redeclaration of foreign procedure"}) {
		if strings.contains(report, part) {
			return true
		}
	}
	return false
}

@(private = "file")
name_of_import :: proc(line: string) -> string {
	words := strings.fields(line)
	if len(words) > 2 {
		return words[1]
	}
	path := strings.trim(words[len(words) - 1], `"`)
	return path[strings.last_index_any(path, ":/") + 1:]
}

@(private = "file")
path_of_import :: proc(line: string) -> string {
	words := strings.fields(line)
	return strings.trim(words[len(words) - 1], `"`)
}

@(private = "file")
parse_report :: proc(report: string, files: []Source_File) -> (file, line, column: int, message: string, ok: bool) {
	marker := strings.index(report, " Error: ")
	open := strings.last_index_byte(report[:max(marker, 0)], '(')
	if marker < 0 || open < 0 {
		return
	}
	place := report[open + 1:strings.last_index_byte(report[:marker], ')')]
	line_text, _, column_text := strings.partition(place, ":")
	base := report[strings.last_index_byte(report[:open], '/') + 1:open]
	for source, i in files {
		if source.name == base {
			return i, strconv.parse_int(line_text) or_else 0, strconv.parse_int(column_text) or_else 0, report[marker + len(" Error: "):], true
		}
	}
	return
}

@(private = "file")
is_about_the_statement :: proc(message: string) -> bool {
	for part in ([]string{"diverging procedure call", "Cannot inline recursive", "is not used", "requires that its result", "results must be used", "requires that the results", "must be used", "Unused expression", "is unused"}) {
		if strings.contains(message, part) {
			return true
		}
	}
	return false
}

@(private = "file")
is_about_missing_arguments :: proc(message: string) -> bool {
	for part in ([]string{"Too few", "Missing", "missing", "Ambiguous", "No procedure", "Failed to determine", "could not determine", "Cannot determine"}) {
		if strings.contains(message, part) {
			return true
		}
	}
	return false
}

@(private = "file")
is_at_a_filler :: proc(written: string, column: int) -> bool {
	at := column - 1
	for filler := strings.index(written, "{}"); filler >= 0; {
		if at >= filler && at < filler + 2 {
			return true
		}
		next := strings.index(written[filler + 2:], "{}")
		if next < 0 {
			break
		}
		filler += 2 + next
	}
	return false
}
