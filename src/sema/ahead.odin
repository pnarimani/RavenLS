package sema

import "../cancellation"
import "../syntax"
import "../workspace"
import "core:sync"
import "core:time"

AHEAD_PATIENCE :: 10 * time.Millisecond

@(private)
Ahead :: struct {
	token:    ^cancellation.Token,
	settings: ^workspace.Settings,
}

take_ahead :: proc(session: ^Session, patience := AHEAD_PATIENCE) -> bool {
	settings := session.files.view.settings
	c, is_free := borrow_ahead(session.cache, session.token, settings, patience)
	if !is_free {
		return false
	}
	if c == nil {
		c = create_program(&session.cache.programs, settings, session.cache.allocator)
	}
	begin_program(c, session)
	session.program = c
	return true
}

resolve_ahead :: proc(session: ^Session, file: ^syntax.File, from: int, deadline: time.Tick) -> (next: int, is_done: bool) {
	c := program_of(session)
	in_program := file_in_program(c, file)
	declarations := syntax.tree(file).decls[:]
	if in_program == nil {
		return len(declarations), true
	}
	visit := Visit{c = c, span = EVERYTHING}
	for next = from; next < len(declarations); {
		c.owner = in_program.package_
		visit_declarations(&visit, in_program, declarations[next:next + 1])
		if cancellation.is_cancelled(session.token) {
			return next, false
		}
		next += 1
		if c.is_aborted || time.tick_diff(deadline, time.tick_now()) >= 0 {
			break
		}
	}
	return next, next >= len(declarations)
}

@(private)
borrow_program :: proc(cache: ^Cache, settings: ^workspace.Settings) -> ^Program {
	sync.guard(&cache.mutex)
	if cache.ahead.settings == settings && cache.ahead.token != nil {
		cancellation.cancel(cache.ahead.token)
		for cache.ahead.settings == settings && cache.ahead.token != nil {
			sync.cond_wait(&cache.returned, &cache.mutex)
		}
	}
	cache.lent += 1
	return pop_idle_locked(cache, settings)
}

@(private)
note_returned :: proc(cache: ^Cache, token: ^cancellation.Token) {
	sync.guard(&cache.mutex)
	cache.lent -= 1
	if cache.ahead.token == token {
		cache.ahead = {}
	}
	sync.broadcast(&cache.returned)
}

@(private = "file")
borrow_ahead :: proc(cache: ^Cache, token: ^cancellation.Token, settings: ^workspace.Settings, patience: time.Duration) -> (c: ^Program, is_free: bool) {
	sync.guard(&cache.mutex)
	started := time.tick_now()
	for cache.lent > 0 {
		left := patience - time.tick_since(started)
		if left <= 0 {
			return
		}
		sync.cond_wait_with_timeout(&cache.returned, &cache.mutex, left)
	}
	cache.lent += 1
	cache.ahead = {token, settings}
	return pop_idle_locked(cache, settings), true
}
