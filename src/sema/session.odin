package sema

import "../cancellation"
import "../snapshot"
import "../syntax"

Session :: struct {
	files:      ^snapshot.Request_Files,
	cache:      ^Cache,
	token:      ^cancellation.Token,
	program:    ^Program,
	kept:       int,
	asked_from: ^syntax.File,
	home:       Maybe(string),
}

begin :: proc(files: ^snapshot.Request_Files, cache: ^Cache, token: ^cancellation.Token) -> Session {
	return {files = files, cache = cache, token = token}
}

ask_from :: proc(session: ^Session, file: ^syntax.File) {
	session.asked_from = file
	session.home = nil
}

end :: proc(session: ^Session) {
	end_within(session, session.cache.budget)
}

@(private = "file")
end_within :: proc(session: ^Session, budget: int) {
	if session.program != nil {
		return_program(session.cache, session.program, min(budget, budget_of(session)))
		session.program = nil
		snapshot.forget_trusted_files(session.files)
	}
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

keep_at_most :: proc(session: ^Session, budget: int) {
	session.kept = budget
}

@(private)
budget_of :: proc(session: ^Session) -> int {
	return min(session.kept, session.cache.budget) if session.kept > 0 else session.cache.budget
}

is_loaded :: proc(session: ^Session, directory: string) -> bool {
	package_, is_known := program_of(session).packages[directory]
	return is_known && package_.is_loaded
}

trim :: proc(session: ^Session, budget := PROGRAM_BUDGET) {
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
