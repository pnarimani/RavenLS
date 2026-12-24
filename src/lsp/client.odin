package lsp

import "../text"

Client :: struct {
	encoding:     text.Encoding,
	capabilities: Client_Capabilities,
	keeps_text:   bool,
}
