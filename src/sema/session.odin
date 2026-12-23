package sema

import "../cancellation"
import "../snapshot"
import "../syntax"

Session :: struct {
	files:  ^snapshot.Request_Files,
	cache:  ^Cache,
	token:  ^cancellation.Token,
	scopes: map[syntax.File_Id]^Scope,
}

begin :: proc(files: ^snapshot.Request_Files, cache: ^Cache, token: ^cancellation.Token, allocator := context.allocator) -> Session {
	return {files, cache, token, make(map[syntax.File_Id]^Scope, allocator)}
}

end :: proc(session: ^Session) {
	for _, scope in session.scopes {
		release_scope(scope)
	}
	delete(session.scopes)
	session.scopes = nil
}

file_scope :: proc(session: ^Session, file: ^syntax.File) -> ^Scope {
	if scope, is_held := session.scopes[file.id]; is_held {
		return scope
	}
	scope := take_scope(session.cache, file)
	session.scopes[file.id] = scope
	return scope
}
