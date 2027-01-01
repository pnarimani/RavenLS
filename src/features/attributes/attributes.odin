package attributes

import "../../lsp"
import "../../request"

FEATURE := request.Feature {
	code_actions = {offer = offer_attributes, kinds = {lsp.QUICK_FIX}},
	commands     = {request.command(COMMAND, add_attribute)},
}

@(private)
COMMAND :: "ravenls.addCustomAttribute"

@(private)
Addition :: struct {
	text_document: lsp.Text_Document_Identifier `json:"textDocument"`,
	name:          string,
}
