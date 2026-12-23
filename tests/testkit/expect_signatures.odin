package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:strings"

expect_signatures :: proc(target: Target, source: string, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	wanted := strings.trim(expected, "\n")
	if wanted == "" {
		report(tester_of(target), loc, "say which signatures are shown, or use expect_no_signatures")
		return
	}
	check_signatures(target, source, wanted, loc)
}

expect_no_signatures :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	check_signatures(target, source, "", loc)
}

expect_signature_documentation :: proc(target: Target, source: string, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	answer, answered := request_signatures(target, source, loc)
	if answered && answer.documentation != expected {
		report(tester_of(target), loc, "wrong documentation of the signature at <|>.\n%s\n--- expected\n%s\n--- actual\n%s", answer.shown, expected, answer.documentation)
	}
}

@(private = "file")
Signatures :: struct {
	text:          string,
	documentation: string,
	shown:         string,
}

@(private = "file")
check_signatures :: proc(target: Target, source, expected: string, loc: runtime.Source_Code_Location) {
	answer, answered := request_signatures(target, source, loc)
	if answered && answer.text != expected {
		report(tester_of(target), loc, "wrong signatures at <|>.\n%s\n--- expected\n%s\n--- actual\n%s", answer.shown, expected, answer.text)
	}
}

@(private = "file")
request_signatures :: proc(target: Target, source: string, loc: runtime.Source_Code_Location) -> (signatures: Signatures, ok: bool) {
	t := tester_of(target)
	session, is_open := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !is_open {
		return
	}
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(t, loc, "the test's code has no cursor <|>")
		return
	}
	params := lsp.Text_Document_Position_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
	}
	answer, answered := request_result(session.client, "textDocument/signatureHelp", params, Maybe(lsp.Signature_Help), loc)
	help := answer.? or_else {}
	signatures.text = render_signatures(help)
	signatures.shown = render_project(session.files)
	if help.active_signature < len(help.signatures) {
		documentation := help.signatures[help.active_signature].documentation.? or_else {}
		signatures.documentation = strings.clone(documentation.value)
	}
	return signatures, answered
}

@(private = "file")
render_signatures :: proc(help: lsp.Signature_Help) -> string {
	b := strings.builder_make()
	for signature, i in help.signatures {
		if i > 0 {
			strings.write_byte(&b, '\n')
		}
		if len(help.signatures) > 1 {
			strings.write_string(&b, "> " if i == help.active_signature else "  ")
		}
		active := signature.active_parameter.? or_else (help.active_parameter.? or_else 0)
		if active < 0 || active >= len(signature.parameters) {
			strings.write_string(&b, signature.label)
			continue
		}
		units := signature.parameters[active].label
		start := text.offset_at(signature.label, {0}, {0, units[0]}, .Utf16)
		end := text.offset_at(signature.label, {0}, {0, units[1]}, .Utf16)
		strings.write_string(&b, signature.label[:start])
		strings.write_string(&b, "<|")
		strings.write_string(&b, signature.label[start:end])
		strings.write_string(&b, "|>")
		strings.write_string(&b, signature.label[end:])
	}
	return strings.to_string(b)
}
