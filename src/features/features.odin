package features

import "../request"
import "collections"
import "completion"
import "definition"
import "document_symbols"
import "folding"
import "formatting"
import "highlight"
import "hover"
import "imports"
import "links"
import "paths"
import "references"
import "rename"
import "selection"
import "signatures"
import "using_actions"
import "variables"
import "workspace_symbols"

ALL := []request.Feature{
	collections.FEATURE,
	completion.FEATURE,
	definition.FEATURE,
	document_symbols.FEATURE,
	folding.FEATURE,
	formatting.FEATURE,
	highlight.FEATURE,
	hover.FEATURE,
	imports.FEATURE,
	links.FEATURE,
	paths.FEATURE,
	references.FEATURE,
	rename.FEATURE,
	selection.FEATURE,
	signatures.FEATURE,
	using_actions.FEATURE,
	variables.FEATURE,
	workspace_symbols.FEATURE,
}
