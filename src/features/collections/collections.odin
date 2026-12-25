package collections

import "../../lsp"
import "../../request"

FEATURE := request.Feature {
	code_actions = {offer = offer_collections, kinds = {lsp.QUICK_FIX}},
	commands     = {request.command(COMMAND, add_collection)},
}

@(private)
COMMAND :: "ravenls.addCollection"

@(private)
Addition :: struct {
	text_document: lsp.Text_Document_Identifier `json:"textDocument"`,
	name:          string,
	directory:     string,
}
