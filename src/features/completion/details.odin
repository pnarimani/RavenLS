package completion

import "../../sema"

@(private)
type_text :: proc(c: ^Completer, type: ^sema.Type) -> string {
	return sema.text_of_type(c.session, type)
}
