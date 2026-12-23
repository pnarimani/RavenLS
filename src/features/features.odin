package features

import "../request"
import "document_symbols"
import "folding"
import "selection"
import "workspace_symbols"

ALL := []request.Feature{
	document_symbols.FEATURE,
	folding.FEATURE,
	selection.FEATURE,
	workspace_symbols.FEATURE,
}
