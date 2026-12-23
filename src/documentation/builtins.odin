package documentation

import "../sema"

symbol_of_builtin :: proc(session: ^sema.Session, builtin: ^sema.Symbol) -> ^sema.Symbol {
	site, is_declared := sema.declaration_of(session, builtin)
	if !is_declared {
		return nil
	}
	documented := sema.symbol_at(session, site.file, site.start)
	return documented if documented != nil && documented.node != nil else nil
}
