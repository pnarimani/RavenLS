package sema

import "../snapshot"
import "core:strings"

Target :: struct {
	path:   string,
	offset: int,
}

target_of :: proc(session: ^Session, symbol: ^Symbol, allocator := context.allocator) -> (target: Target, ok: bool) {
	site := declaration_of(session, symbol) or_return
	return {strings.clone(site.file.path, allocator), site.start}, true
}

find_target :: proc(session: ^Session, target: Target) -> ^Symbol {
	file := snapshot.hold_file(session.files, target.path)
	if file == nil {
		return nil
	}
	return symbol_at(session, file, target.offset)
}

is_target :: proc(session: ^Session, symbol: ^Symbol, target: Target) -> bool {
	site, is_declared := declaration_of(session, symbol)
	return is_declared && site.start == target.offset && site.file.path == target.path
}
