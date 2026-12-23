package features

import "../request"
import "completion"
import "definition"
import "document_symbols"
import "folding"
import "imports"
import "links"
import "paths"
import "selection"
import "workspace_symbols"

ALL := []request.Feature{
	completion.FEATURE,
	definition.FEATURE,
	document_symbols.FEATURE,
	folding.FEATURE,
	imports.FEATURE,
	links.FEATURE,
	paths.FEATURE,
	selection.FEATURE,
	workspace_symbols.FEATURE,
}
