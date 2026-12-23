package features

import "../request"
import "document_symbols"
import "folding"
import "workspace_symbols"

ALL := []request.Feature{
	document_symbols.FEATURE,
	folding.FEATURE,
	workspace_symbols.FEATURE,
}
