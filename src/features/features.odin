package features

import "../request"
import "collections"
import "completion"
import "coroutine_fixes"
import "default_context"
import "definition"
import "document_symbols"
import "fill_fields"
import "folding"
import "formatting"
import "highlight"
import "hover"
import "imports"
import "inlay_hints"
import "invert_if"
import "links"
import "parameters"
import "paths"
import "readonly_pointers"
import "references"
import "rename"
import "selection"
import "semantic_tokens"
import "signatures"
import "switch_cases"
import "using_actions"
import "variables"
import "workspace_symbols"

ALL := []request.Feature{
	collections.FEATURE,
	completion.FEATURE,
	coroutine_fixes.FEATURE,
	default_context.FEATURE,
	definition.FEATURE,
	document_symbols.FEATURE,
	fill_fields.FEATURE,
	folding.FEATURE,
	formatting.FEATURE,
	highlight.FEATURE,
	hover.FEATURE,
	imports.FEATURE,
	inlay_hints.FEATURE,
	invert_if.FEATURE,
	links.FEATURE,
	parameters.FEATURE,
	paths.FEATURE,
	readonly_pointers.FEATURE,
	references.FEATURE,
	rename.FEATURE,
	selection.FEATURE,
	semantic_tokens.FEATURE,
	signatures.FEATURE,
	switch_cases.FEATURE,
	using_actions.FEATURE,
	variables.FEATURE,
	workspace_symbols.FEATURE,
}
