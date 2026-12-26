package sema

import "../cancellation"
import "../snapshot"
import "../syntax"

Session :: struct {
	files:   ^snapshot.Request_Files,
	cache:   ^Cache,
	token:   ^cancellation.Token,
	program: ^Program,
	kept:    map[Kept]rawptr,
}

@(private = "file")
Kept :: struct {
	type:       typeid,
	file:       syntax.File_Id,
	start, end: int,
}

begin :: proc(files: ^snapshot.Request_Files, cache: ^Cache, token: ^cancellation.Token) -> Session {
	return {files = files, cache = cache, token = token}
}

end :: proc(session: ^Session) {
	end_within(session, max(int))
}

@(private = "file")
end_within :: proc(session: ^Session, budget: int) {
	if session.program != nil {
		return_program(session.cache, session.program, min(budget, budget_of(session)))
		session.program = nil
		snapshot.forget_trusted_files(session.files)
	}
	session.kept = nil
}

@(private)
program_of :: proc(session: ^Session) -> ^Program {
	if session.program == nil {
		session.program = take_program(session.cache, session)
	}
	skip_too_deep(session.program)
	session.program.owner = &session.program.scratch
	return session.program
}

kept_at :: proc(session: ^Session, $T: typeid, file: ^syntax.File, start: int, end := 0) -> ^T {
	return (^T)(session.kept[{typeid_of(T), file.id, start, end}])
}

keep_at :: proc(session: ^Session, value: ^$T, file: ^syntax.File, start: int, end := 0) {
	session.kept[{typeid_of(T), file.id, start, end}] = value
}

is_cut_off :: proc(session: ^Session) -> bool {
	c := session.program
	return c != nil && c.is_aborted && !c.is_too_deep
}

@(private)
budget_of :: proc(session: ^Session) -> int {
	return room_in(session.cache)
}

is_loaded :: proc(session: ^Session, directory: string) -> bool {
	package_, is_known := program_of(session).packages[directory]
	return is_known && package_.is_loaded
}

trim :: proc(session: ^Session, budget := max(int)) {
	end_within(session, budget)
	snapshot.drop_files(session.files)
}

memory_held :: proc(session: ^Session) -> int {
	total := memory_of_packages(session.program) if session.program != nil else 0
	for file in session.files.held {
		total += syntax.memory_of(file)
	}
	return total
}
