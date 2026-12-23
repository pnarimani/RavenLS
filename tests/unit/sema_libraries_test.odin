package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"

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
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
	symbol := sema.symbol_at(&resolver.session, file, strings.index(file.text, name))
	testing.expect_value(t, sema.text_of_type(&resolver.session, sema.type_of(&resolver.session, symbol)), expected, loc = loc)
}

@(private = "file")
library_path :: proc(project: Library_Project) -> string {
	return testkit.path_in(workspace.canonical_path(project.library), "shapes/shapes.odin")
}

@(test)
libraries_are_only_checked_for_changes_once_in_a_while :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	project.resolver.cache.library_interval = time.Hour
	expect_type_in_next_request(t, project, "side", "int")
	expect_type_in_next_request(t, project, "width", "int")

	testkit.write_file(project.library, "shapes/shapes.odin", "package shapes\n\nSIDE :: \"wide\"\n")
	expect_type_in_next_request(t, project, "side", "int")
	project.resolver.cache.library_interval = 0
	expect_type_in_next_request(t, project, "side", "string")
}

@(test)
project_files_are_checked_for_every_request :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	project.resolver.cache.library_interval = time.Hour
	expect_type_in_next_request(t, project, "width", "int")
	testkit.write_file(project.directory, "render/render.odin", "package render\n\nWIDTH :: \"wide\"\n")
	expect_type_in_next_request(t, project, "width", "string")
}

@(test)
a_reported_change_to_a_library_is_seen_at_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	project.resolver.cache.library_interval = time.Hour
	expect_type_in_next_request(t, project, "side", "int")

	testkit.write_file(project.library, "shapes/shapes.odin", "package shapes\n\nSIDE :: \"wide\"\n")
	workspace.forget_source(&project.resolver.sources, library_path(project))
	expect_type_in_next_request(t, project, "side", "string")
}

@(test)
a_renamed_folder_is_seen_in_libraries_at_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	project.resolver.cache.library_interval = time.Hour
	expect_type_in_next_request(t, project, "side", "int")

	library := workspace.canonical_path(project.library)
	workspace.use_aliases(&project.resolver.sources, {{given = "/opened/library", canonical = library}})
	expect_type_in_next_request(t, project, "side", "int")
	expect_type_in_next_request(t, project, "side", "int")
	file := snapshot.hold_file(&project.resolver.files, library_path(project))
	testing.expect_value(t, file.uri, "file:///opened/library/shapes/shapes.odin")
}

@(test)
an_open_library_file_replaces_the_one_on_disk_until_it_is_closed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	resolver := project.resolver
	resolver.cache.library_interval = time.Hour
	expect_type_in_next_request(t, project, "side", "int")

	on_disk := resolver.view
	opened := syntax.create(&resolver.documents, library_path(project), 1, "package shapes\n\nSIDE :: \"wide\"\n")
	testkit.end_resolving(resolver)
	resolver.view = snapshot.create({settings = on_disk.settings, listings = on_disk.listings, sources = on_disk.sources, open_files = {opened}})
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
	project.resolver.cache.library_interval = time.Hour
	expect_type_in_next_request(t, project, "side", "int")
	expect_type_in_next_request(t, project, "side", "int")

	testkit.write_file(project.library, "shapes/shapes.odin", "package shapes\n\nWIDE :: 1\nSIDE :: \"wide\"\n")
	file := snapshot.hold_file(&project.resolver.files, library_path(project))
	names := sema.names_in(&project.resolver.session, file)
	testing.expect(t, !strings.contains(file.text, "WIDE"))
	testing.expect(t, len(names) > 0)
}

@(test)
library_files_are_not_trusted_when_a_dependency_changed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := open_library_project()
	defer close_library_project(project)
	resolver := project.resolver
	resolver.cache.library_interval = time.Hour
	unit_type :: proc(resolver: ^testkit.Resolver, path: string) -> string {
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
		_ = sema.package_in(&resolver.session, resolver.directory)
		file := snapshot.hold_file(&resolver.files, path)
		symbol := sema.symbol_at(&resolver.session, file, strings.index(file.text, "UNIT"))
		return sema.text_of_type(&resolver.session, sema.type_of(&resolver.session, symbol))
	}
	testing.expect_value(t, unit_type(resolver, library_path(project)), "untyped integer")
	testkit.write_file(project.library, "units/units.odin", "package units\n\nUNIT :: \"wide\"\n")
	workspace.forget_source(&resolver.sources, testkit.path_in(workspace.canonical_path(project.library), "units/units.odin"))
	testing.expect_value(t, unit_type(resolver, library_path(project)), "untyped string")
}
