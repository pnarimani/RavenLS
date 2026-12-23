package unit_tests

import "../../src/lsp"
import "../../src/request"
import "../../src/usages"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
Described :: struct {
	ctx:   ^request.Context,
	lines: [dynamic]string,
}

@(private = "file")
describe_usages :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []string {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	subject, _ := usages.subject_at(&search, ctx.file, request.offset_at(ctx, params.position))
	described := Described{ctx, make([dynamic]string)}
	usages.visit(&search, &subject, &described, proc(usage: ^usages.Usage, described: ^Described) {
		line_start := strings.last_index_byte(usage.file.text[:usage.start], '\n') + 1
		line_end := usage.start + strings.index_byte(usage.file.text[usage.start:], '\n')
		line := strings.trim_space(usage.file.text[line_start:line_end])
		role := fmt.aprintf("%v%s", usage.role, " of a part" if usage.is_partial else "")
		if usage.argument != usages.NOT_AN_ARGUMENT {
			role = fmt.aprintf("%s as argument %d", role, usage.argument)
		}
		append(&described.lines, fmt.aprintf("%s: %s", line, role))
	})
	return described.lines[:]
}

@(private = "file")
expect_roles :: proc(t: ^testing.T, source: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{methods = []request.Method{request.method("test/describeUsages", describe_usages)}}}
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	code := files[0].source.text
	testkit.open_document(client, files[0].path, code)
	params := lsp.Text_Document_Position_Params{{testkit.uri_in(client, files[0].path)}, testkit.position_in(client, code, files[0].source.cursor.?)}
	lines, _ := testkit.request_result(client, "test/describeUsages", params, []string, loc)
	testing.expect_value(t, strings.join(lines, "\n"), strings.join(expected, "\n"), loc = loc)
}

@(test)
a_usage_of_a_variable_tells_what_the_code_does_with_it :: proc(t: ^testing.T) {
	expect_roles(t, `
package game

Point :: struct { x: int, near: ^Point, all: [2]int }

move :: proc(point: Point, by: ^Point, more := 1) {}

main :: proc() {
	po<|>int: Point
	point = {}
	point.x += 1
	point.near.x = 2
	point.all[1] = 3
	other := &point
	part := &point.all[0]
	whole := point.all[:]
	move(point, &point)
	move(point.near^, nil, more = point.x)
	for &one in point.all {}
	for one in point.all {}
	(point) = point
	point = move_all(1, point)
}
`, {
		"point: Point: Declaration",
		"point = {}: Write",
		"point.x += 1: Read_Write of a part",
		"point.near.x = 2: Read of a part",
		"point.all[1] = 3: Write of a part",
		"other := &point: Address",
		"part := &point.all[0]: Address of a part",
		"whole := point.all[:]: Place of a part",
		"move(point, &point): Read as argument 0",
		"move(point, &point): Address as argument 1",
		"move(point.near^, nil, more = point.x): Read of a part as argument 0",
		"move(point.near^, nil, more = point.x): Read of a part as argument 2",
		"for &one in point.all {}: Place of a part",
		"for one in point.all {}: Read of a part",
		"(point) = point: Write",
		"(point) = point: Read",
		"point = move_all(1, point): Write",
		"point = move_all(1, point): Read as argument 1",
	})
}

@(test)
a_usage_in_an_unfinished_list_is_read :: proc(t: ^testing.T) {
	expect_roles(t, `
package game

main :: proc() {
	po<|>int, other: int
	point, other
	print(other)
}
`, {"point, other: int: Declaration", "point, other: Read"})
}

@(test)
a_usage_of_a_procedure_tells_whether_it_is_called :: proc(t: ^testing.T) {
	expect_roles(t, `
package game

@(deferred_none = done)
start :: proc() {}

do<|>ne :: proc() {}
quit :: done
finish :: proc{done}

main :: proc() {
	done()
	callback := done
	defer (done)()
	finish()
}
`, {"@(deferred_none = done): Attribute", "done :: proc() {}: Declaration", "quit :: done: Read", "finish :: proc{done}: Group_Member", "done(): Call", "callback := done: Read", "defer (done)(): Call", "finish(): Call"})
}

@(test)
a_usage_tells_names_of_arguments_and_fields_from_values :: proc(t: ^testing.T) {
	expect_roles(t, `
package game

move :: proc(st<|>ep: int) { _ = step }

main :: proc() { move(step = 2) }
`, {"move :: proc(step: int) { _ = step }: Declaration", "move :: proc(step: int) { _ = step }: Read", "main :: proc() { move(step = 2) }: Argument_Name as argument 0"})
	expect_roles(t, `
package game

Point :: struct { <|>x: int }

main :: proc() {
	point := Point{x = 1}
	point.x = 2
	names := [2]int{0 = point.x}
}
`, {"Point :: struct { x: int }: Declaration", "point := Point{x = 1}: Field_Name", "point.x = 2: Write", "names := [2]int{0 = point.x}: Read"})
}

@(test)
a_usage_tells_types_labels_and_qualifiers :: proc(t: ^testing.T) {
	expect_roles(t, `
package game

Po<|>int :: struct { near: ^Point }

find :: proc(all: []Point) -> int { return size_of(Point) }
origin := Point{}
`, {"Point :: struct { near: ^Point }: Declaration", "Point :: struct { near: ^Point }: Type", "find :: proc(all: []Point) -> int { return size_of(Point) }: Type", "find :: proc(all: []Point) -> int { return size_of(Point) }: Type as argument 0", "origin := Point{}: Type"})
	expect_roles(t, `
package game

main :: proc() {
	ou<|>ter: for { break outer }
}
`, {"outer: for { break outer }: Declaration", "outer: for { break outer }: Label"})
	expect_roles(t, `
package game

import te<|>xt "core:strings"

builder: text.Builder
`, {"import text \"core:strings\": Declaration", "builder: text.Builder: Qualifier"})
}
