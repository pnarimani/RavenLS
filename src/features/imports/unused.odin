package imports

import "../../request"
import "../../syntax"

@(private)
find_unused :: proc(ctx: ^request.Context, imported: []syntax.Import) -> []syntax.Import {
	if len(imported) == 0 || len(syntax.errors(ctx.file)) > 0 {
		return nil
	}
	return request.unused_imports(ctx.file.text, ctx.file.path, imported)
}
