package unit_tests

import "../../src/documentation"
import "../testkit"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
Place :: struct {
	kind:   documentation.Word_Kind,
	source: string,
}

@(private = "file", rodata)
PLACES := []Place {
	{.Attribute, "package game\n\n@(<|>)\n"},
	{.Attribute, "package game\n\n@(objc_class=\"X\", <|>)\nEntity :: struct {}\n"},
	{.Directive, "package game\n\n#<|>\n"},
	{.Directive, "package game\n\nmain :: proc() {\n\t#<|>\n}\n"},
	{.Directive, "package game\n\nvalue := #<|>\n"},
	{.Directive, "package game\n\nvalue: #<|>\n"},
	{.Directive, "package game\n\nPoint :: struct #<|> {}\n"},
	{.Directive, "package game\n\nPoint :: struct {\n\t#<|>\n}\n"},
	{.Directive, "package game\n\nEither :: union #<|> {}\n"},
	{.Directive, "package game\n\nmain :: proc(#<|>x: int) {}\n"},
	{.Directive, "package game\n\nmain :: proc() -> int #<|> {}\n"},
	{.Directive, "package game\n\nsum :: asm(a: u64) [ #<|> ] { mov a, a }\n"},
	{.Struct_Tag, "package game\n\nEntity :: struct {\n\tname: string `<|>`\n}\n"},
	{.File_Tag, "#+<|>\npackage game\n"},
	{.Feature, "#+feature <|>\npackage game\n"},
	{.Vet_Flag, "#+vet <|>\npackage game\n"},
	{.Analysis, "#+analysis <|>\npackage game\n"},
}

@(private = "file", rodata)
NOT_OFFERED := []string{"builtin"}

@(test)
completion_and_hover_know_the_same_words_of_the_language :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	offered: [documentation.Word_Kind][dynamic]string
	for place in PLACES {
		client := testkit.start_editor(t, {})
		defer testkit.stop_server(client)
		for label in testkit.offered_labels(client, place.source) {
			testing.expectf(t, documentation.explanation_of(place.kind, label) != "", "%v %q is offered without an explanation", place.kind, label)
			append(&offered[place.kind], strings.clone(label))
		}
	}
	for kind in ([]documentation.Word_Kind{.Attribute, .Directive, .Struct_Tag, .File_Tag, .Feature, .Vet_Flag, .Analysis}) {
		for word in documentation.words_of(kind) {
			testing.expectf(t, slice.contains(offered[kind][:], word.name) || slice.contains(NOT_OFFERED, word.name), "%v %q is explained but never offered", kind, word.name)
		}
	}
}
