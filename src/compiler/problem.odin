package compiler

import "../lsp"
import "../syntax"

Problem :: struct {
	start, end: int,
	severity:   lsp.Diagnostic_Severity,
	is_syntax:  bool,
	message:    string,
	label:      string,
	tags:       []lsp.Diagnostic_Tag,
	related:    []Related,
	unchecked:  []string,
}

Related :: struct {
	path:         string,
	start, end:   int,
	message:      string,
	location:     lsp.Location,
	version:      syntax.File_Id,
	is_call_site: bool,
}
