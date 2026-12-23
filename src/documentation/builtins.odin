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

Written_Signature :: struct {
	name:       string,
	parameters: []string,
	result:     string,
}

written_signature_of :: proc(builtin: string) -> (signature: Written_Signature, ok: bool) {
	for written in WRITTEN_SIGNATURES {
		if written.name == builtin {
			return written, true
		}
	}
	return
}

@(private = "file", rodata)
WRITTEN_SIGNATURES := []Written_Signature {
	{"compress_values", {"values: ..."}, "Struct_Or_Array_Like_Type"},
	{"expand_values", {"value: Struct_Or_Array"}, "(A, B, C, ...)"},
	{"min", {"values: ..T"}, "T"},
	{"soa_unzip", {"value: $S/#soa[]$E"}, "(slices: ...)"},
	{"soa_zip", {"slices: ..."}, "#soa[]Struct"},
	{"unreachable", {}, "!"},
}
