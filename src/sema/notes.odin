package sema

import "../syntax"
import "base:runtime"

@(private)
Note_Key :: struct {
	file:   syntax.File_Id,
	offset: int,
}

recall :: proc(session: ^Session, file: ^syntax.File, offset: int) -> (note: rawptr, ok: bool) {
	found := file_in_program(program_of(session), file)
	if found == nil {
		return
	}
	return found.package_.notes[{file.id, offset}]
}

note_allocator :: proc(session: ^Session, file: ^syntax.File) -> (allocator: runtime.Allocator, ok: bool) {
	c := program_of(session)
	found := file_in_program(c, file)
	if found == nil || is_cancelled(c) || c.is_too_deep {
		return
	}
	return found.package_.allocator, true
}

remember :: proc(session: ^Session, file: ^syntax.File, offset: int, note: rawptr) {
	if found := file_in_program(program_of(session), file); found != nil {
		found.package_.notes[{file.id, offset}] = note
	}
}
