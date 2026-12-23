package sema

import "../cancellation"
import "../snapshot"
import "../syntax"

Session :: struct {
	files:   ^snapshot.Request_Files,
	cache:   ^Cache,
	token:   ^cancellation.Token,
	program: ^Program,
}

begin :: proc(files: ^snapshot.Request_Files, cache: ^Cache, token: ^cancellation.Token) -> Session {
	return {files = files, cache = cache, token = token}
}

end :: proc(session: ^Session) {
	end_within(session, session.cache.budget)
}

@(private = "file")
end_within :: proc(session: ^Session, budget: int) {
	if session.program != nil {
		return_program(session.cache, session.program, min(budget, session.cache.budget))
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
