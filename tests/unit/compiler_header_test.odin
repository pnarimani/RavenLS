package unit_tests

import "../../src/services/checking"
import "../../src/workspace"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
header_of :: proc(code: string, target := "linux_amd64", project := "") -> checking.Header {
	parsed, _ := workspace.parse_target(target)
	return checking.read_header(code, parsed, context.temp_allocator, project)
}

@(test)
a_header_names_the_package_and_its_imports :: proc(t: ^testing.T) {
	header := header_of(`#+vet unused
// import "core:commented"
package game

import "core:fmt"
import strs "core:strings"
import   . "../engine"
import "core:os" ; import "core:mem"
	import "core:time"
import_count := "core:nothing"
/* import "core:block"
/* nested */
import "core:still_block" */

pattern := "sources/*.odin"
quote := '"'
import "core:last"

main :: proc() { text := "import" }
`)
	testing.expect_value(t, header.package_name, "game")
	expected := []string{"core:fmt", "core:strings", "../engine", "core:os", "core:mem", "core:time", "core:last"}
	testing.expectf(t, slice.equal(header.imports, expected), "got %q", header.imports)
	testing.expect(t, header.declares_main)
	testing.expect(t, header.is_included)
}

@(test)
only_a_procedure_called_main_at_file_scope_is_an_entry_point :: proc(t: ^testing.T) {
	testing.expect(t, !header_of("package game\nmain_menu :: proc() {}\n").declares_main)
	testing.expect(t, !header_of("package game\nmenu :: proc() {\n\tmain :: proc() {}\n}\n").declares_main)
	testing.expect(t, header_of("package game\nmain::proc() {}\n").declares_main)
}

@(test)
build_tags_decide_whether_a_file_takes_part :: proc(t: ^testing.T) {
	cases := []struct {code: string, is_included: bool}{
		{"package game\n", true},
		{"#+build ignore\npackage game\n", false},
		{"#+ignore\npackage game\n", false},
		{"#+build linux\npackage game\n", true},
		{"#+build windows, darwin\npackage game\n", false},
		{"#+build !linux\npackage game\n", false},
		{"#+build linux\n#+build arm64\npackage game\n", false},
		{"#+vet\n#+build windows\npackage game\n", false},
		{"// #+build windows\npackage game\n", true},
		{"package game\n#+build windows\n", true},
		{"", false},
		{"heal :: proc() {}\n", true},
	}
	for c in cases {
		testing.expectf(t, header_of(c.code).is_included == c.is_included, "%q", c.code)
	}
}

@(test)
build_tags_for_a_project_decide_whether_a_file_takes_part :: proc(t: ^testing.T) {
	cases := []struct {code: string, is_included: bool}{
		{"#+build-project-name game\npackage game\n", true},
		{"#+build-project-name other\npackage game\n", false},
		{"#+build-project-name other, game\npackage game\n", true},
		{"#+build-project-name game other\npackage game\n", false},
		{"#+build-project-name !other\npackage game\n", true},
		{"#+build-project-name !game\npackage game\n", false},
		{"#+build-project-name game\n#+build-project-name other\npackage game\n", false},
		{"#+build-project-name game // chosen\npackage game\n", true},
		{"#+build-project-name Game\npackage game\n", false},
		{"#+build-project-name game, \npackage game\n", true},
		{"#+build-project-name \npackage game\n", true},
	}
	for c in cases {
		testing.expectf(t, header_of(c.code, "linux_amd64", "game").is_included == c.is_included, "%q", c.code)
	}
	testing.expect(t, header_of("#+build-project-name !game\npackage game\n", "linux_amd64", "").is_included)
	testing.expect(t, !header_of("#+build-project-name game\npackage game\n", "linux_amd64", "").is_included)
}

@(test)
broken_code_still_has_a_header :: proc(t: ^testing.T) {
	for code in ([]string{"package", "import", "import \"", "import x", "/*", "#+build", "#+", "\"", "package game\nimport \"core:fmt"}) {
		header_of(code)
	}
}

@(test)
code_inside_strings_and_comments_is_not_read :: proc(t: ^testing.T) {
	for quote in ([]string{"`", "```", "\"\"\""}) {
		context.allocator = context.temp_allocator
		inside := "\nmain :: proc() {}\nimport \"core:fake\"\npackage fake\n/*\n"
		header := header_of(strings.concatenate({"package game\n\nTEMPLATE :: ", quote, inside, quote, "\nimport \"core:fmt\"\n"}))
		testing.expect_value(t, header.package_name, "game")
		testing.expectf(t, !header.declares_main, "read main inside %s", quote)
		testing.expectf(t, slice.equal(header.imports, []string{"core:fmt"}), "read %q inside %s", header.imports, quote)
	}
	header := header_of("/* `\n/* package fake\n*/ main :: proc() {}\n*/\npackage game\nmain :: proc() {}\n")
	testing.expect_value(t, header.package_name, "game")
	testing.expect(t, header.declares_main)
	closed := header_of("package game\nA :: ```\n` ``\nmain :: proc() {}\n```\nB :: \"\"\"\n\\\"\"\"\nmain :: proc() {}\n\"\"\"\nC :: \"\"\nD :: `one`\n")
	testing.expect(t, !closed.declares_main)
	testing.expect(t, header_of("package game\nA :: ``` ``` /* */ // `\nmain :: proc() {}\n").declares_main)
}
