package unit_tests

import "../../src/files"
import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
Library_Project :: struct {
	directory, library: string,
	resolver:           ^testkit.Resolver,
}

@(private = "file")
open_library_project :: proc() -> Library_Project {
	files, _ := testkit.parse_project("\n=== main.odin\npackage game\n\nimport \"shared:shapes\"\nimport \"render\"\n\nside := shapes.SIDE\nwidth := render.WIDTH\n=== render/render.odin\npackage render\n\nWIDTH :: 1\n")
	directory := testkit.create_directory(files)
	files, _ = testkit.parse_project("\n=== shapes/shapes.odin\npackage shapes\n\nimport \"../units\"\n\nSIDE :: 1\nUNIT :: units.UNIT\n=== units/units.odin\npackage units\n\nUNIT :: 1\n")
	library := testkit.create_directory(files)
	testkit.write_file(directory, workspace.CONFIG_NAME, fmt.tprintf(`{{"odin_root": %q, "collections": {{"shared": %q}}}}`, ODIN_ROOT, library))
	return {directory, library, testkit.open_resolver(directory)}
}

@(private = "file")
close_library_project :: proc(project: Library_Project) {
	testkit.close_resolver(project.resolver)
	testkit.remove_directory(project.directory)
	testkit.remove_directory(project.library)
}

@(private = "file")
expect_type_in_next_request :: proc(t: ^testing.T, project: Library_Project, name, expected: string, loc := #caller_location) {
	resolver := project.resolver
	testkit.end_resolving(resolver)
	testkit.begin_resolving(resolver)
	file := snapshot.hold_file(&resolver.held, testkit.path_in(resolver.directory, "main.odin"))
	symbol := sema.symbol_at(&resolver.session, file, strings.index(file.text, name))
	testing.expect_value(t, sema.text_of_type(&resolver.session, sema.type_of(&resolver.session, symbol)), expected, loc = loc)
}

@(private = "file")
library_path :: proc(project: Library_Project) -> string {
	return testkit.path_in(workspace.canonical_path(project.library), "shapes/shapes.odin")
}

@(private = "file")
report :: proc(project: Library_Project, paths: ..string) {
	testkit.end_resolving(project.resolver)
	testkit.report_changes(project.resolver, ..paths)
	testkit.begin_resolving(project.resolver)
}

@(test)
a_change_is_seen_once_it_is_reported :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	expect_type_in_next_request(t, project, "side", "int")
	expect_type_in_next_request(t, project, "width", "int")

	testkit.write_file(project.library, "shapes/shapes.odin", "package shapes\n\nSIDE :: \"wide\"\n")
	expect_type_in_next_request(t, project, "side", "int")
	report(project, library_path(project))
	expect_type_in_next_request(t, project, "side", "string")
}

@(test)
a_renamed_folder_is_seen_in_libraries_at_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	resolver := project.resolver
	expect_type_in_next_request(t, project, "side", "int")

	library := workspace.canonical_path(project.library)
	files.use_aliases(&resolver.store, {{given = "/opened/library", canonical = library}})
	testkit.end_resolving(resolver)
	root := files.create_root(&resolver.store)
	contents := resolver.view^
	contents.root = root
	contents.open_files = nil
	view := snapshot.create(contents, resolver.view.allocator)
	files.release(root)
	snapshot.release(resolver.view)
	resolver.view = view
	testkit.begin_resolving(resolver)
	expect_type_in_next_request(t, project, "side", "int")
	file := snapshot.hold_file(&resolver.held, library_path(project))
	testing.expect_value(t, file.uri, "file:///opened/library/shapes/shapes.odin")
}

@(test)
an_open_library_file_replaces_the_one_on_disk_until_it_is_closed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	resolver := project.resolver
	expect_type_in_next_request(t, project, "side", "int")

	on_disk := resolver.view
	opened := syntax.create(&resolver.documents, library_path(project), 1, "package shapes\n\nSIDE :: \"wide\"\n")
	testkit.end_resolving(resolver)
	resolver.view = snapshot.with_file(on_disk, opened)
	testkit.begin_resolving(resolver)
	expect_type_in_next_request(t, project, "side", "string")

	testkit.end_resolving(resolver)
	snapshot.release(resolver.view)
	syntax.release(opened)
	resolver.view = on_disk
	testkit.begin_resolving(resolver)
	expect_type_in_next_request(t, project, "side", "int")
}

@(test)
a_request_sees_the_library_files_that_its_answers_are_based_on :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	expect_type_in_next_request(t, project, "side", "int")
	expect_type_in_next_request(t, project, "side", "int")

	testkit.write_file(project.library, "shapes/shapes.odin", "package shapes\n\nWIDE :: 1\nSIDE :: \"wide\"\n")
	file := snapshot.hold_file(&project.resolver.held, library_path(project))
	names := sema.names_in(&project.resolver.session, file)
	testing.expect(t, !strings.contains(file.text, "WIDE"))
	testing.expect(t, len(names) > 0)
}

@(test)
library_packages_are_loaded_again_when_a_dependency_changed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	resolver := project.resolver
	unit_type :: proc(resolver: ^testkit.Resolver, path: string) -> string {
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
		_ = sema.package_in(&resolver.session, resolver.directory)
		file := snapshot.hold_file(&resolver.held, path)
		symbol := sema.symbol_at(&resolver.session, file, strings.index(file.text, "UNIT"))
		return sema.text_of_type(&resolver.session, sema.type_of(&resolver.session, symbol))
	}
	testing.expect_value(t, unit_type(resolver, library_path(project)), "untyped integer")
	testkit.write_file(project.library, "units/units.odin", "package units\n\nUNIT :: \"wide\"\n")
	report(project, testkit.path_in(workspace.canonical_path(project.library), "units/units.odin"))
	testing.expect_value(t, unit_type(resolver, library_path(project)), "untyped string")
}
