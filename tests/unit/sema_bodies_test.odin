package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "core:odin/ast"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
BODIES_PROJECT :: `
=== main.odin
package game

import "shapes"

main :: proc() { shapes.area(2) }
=== shapes/shapes.odin
package shapes

SIDES :: 4
area :: proc(size: int) -> int {
	doubled := size * SIDES
	helper := proc(value: int) -> int { return value + SIDES }
	return helper(doubled)
}
unused :: proc() { missing := SIDES }
`

@(private = "file")
Bodies_Project :: struct {
	directory: string,
	resolver:  ^testkit.Resolver,
	shapes:    ^syntax.File,
}

@(private = "file")
open_bodies_project :: proc() -> (project: Bodies_Project) {
	files, _ := testkit.parse_project(BODIES_PROJECT)
	project.directory = testkit.create_directory(files)
	testkit.configure_odin_root(project.directory, ODIN_ROOT)
	project.resolver = testkit.open_resolver(project.directory)
	project.shapes = snapshot.hold_file(&project.resolver.files, testkit.path_in(project.resolver.directory, "shapes/shapes.odin"))
	return
}

@(private = "file")
close_bodies_project :: proc(project: Bodies_Project) {
	testkit.close_resolver(project.resolver)
	testkit.remove_directory(project.directory)
}

@(private = "file")
body_named :: proc(file: ^syntax.File, name: string) -> ^ast.Proc_Lit {
	for declaration in syntax.tree(file).decls {
		value := declaration.derived.(^ast.Value_Decl) or_continue
		if value.names[0].derived.(^ast.Ident).name == name {
			return value.values[0].derived.(^ast.Proc_Lit) or_else nil
		}
	}
	return nil
}

@(test)
files_on_disk_are_read_without_their_bodies :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_bodies_project()
	defer close_bodies_project(project)
	testing.expect(t, syntax.is_body_skipped(project.shapes, body_named(project.shapes, "area")))
}

@(test)
names_in_bodies_of_files_on_disk_resolve :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_bodies_project()
	defer close_bodies_project(project)
	session := &project.resolver.session
	code := project.shapes.text
	doubled := sema.symbol_at(session, project.shapes, strings.last_index(code, "doubled"))
	testing.expect(t, doubled != nil)
	testing.expect_value(t, sema.text_of_type(session, sema.type_of(session, doubled)), "int")
	sum := strings.index(code, "value + SIDES")
	testing.expect_value(t, sema.text_of_type(session, sema.type_between(session, project.shapes, sum, sum + len("value + SIDES"))), "int")

	package_ := sema.package_in(session, testkit.path_in(project.resolver.directory, "shapes"))
	testing.expect_value(t, len(package_.bodies), 1)
	names := make([dynamic]string)
	for name in sema.names_in(session, project.shapes) {
		append(&names, code[name.start:name.end])
		testing.expectf(t, name.symbol != nil, "%q is unknown", code[name.start:name.end])
	}
	testing.expect(t, slice.contains(names[:], "missing"))
	testing.expect(t, slice.contains(names[:], "helper"))
}
