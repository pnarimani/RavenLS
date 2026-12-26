package unit_tests

import "../../src/cancellation"
import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

@(private = "file")
AHEAD_PROJECT :: `
=== main.odin
package game

import "render"

first :: proc() -> int {
	return render.WIDTH
}

second :: proc() -> int {
	return first() + render.WIDTH
}

third :: proc() {
	total := second()
	_ = total + first()
}
=== render/render.odin
package render

WIDTH :: 1
`

@(private = "file")
open_ahead :: proc(source := AHEAD_PROJECT) -> (resolver: ^testkit.Resolver, file: ^syntax.File) {
	files, _ := testkit.parse_project(source)
	directory := testkit.create_directory(files)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	resolver = testkit.open_resolver(directory)
	testkit.end_resolving(resolver)
	testkit.begin_resolving(resolver)
	file = snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin", context.temp_allocator))
	return
}

@(private = "file")
close_ahead :: proc(resolver: ^testkit.Resolver) {
	directory := strings.clone(resolver.directory, context.temp_allocator)
	defer testkit.remove_directory(directory)
	testkit.close_resolver(resolver)
}

@(private = "file")
findings_kept :: proc(cache: ^sema.Cache) -> (count: int) {
	for c in cache.idle {
		for _, package_ in c.packages {
			count += len(package_.memo)
		}
	}
	return
}

@(private = "file")
resolve_all_ahead :: proc(resolver: ^testkit.Resolver, file: ^syntax.File, patience: time.Duration) -> (slices: int) {
	token: cancellation.Token
	next := 0
	for is_done := false; !is_done; slices += 1 {
		session := sema.begin(&resolver.files, &resolver.cache, &token)
		defer sema.end(&session)
		assert(sema.take_ahead(&session))
		next, is_done = sema.resolve_ahead(&session, file, next, time.tick_add(time.tick_now(), patience))
	}
	return
}

@(test)
a_file_resolved_ahead_needs_no_more_findings_for_its_names :: proc(t: ^testing.T) {
	resolver, file := open_ahead()
	defer close_ahead(resolver)
	testing.expect_value(t, resolve_all_ahead(resolver, file, time.Second), 1)
	resolved := findings_kept(&resolver.cache)
	testing.expect(t, resolved > 0)
	_ = sema.names_in(&resolver.session, file, context.temp_allocator)
	testkit.end_resolving(resolver)
	testing.expect_value(t, findings_kept(&resolver.cache), resolved)
	testkit.begin_resolving(resolver)
}

@(test)
work_ahead_stops_at_its_deadline_and_goes_on_where_it_stopped :: proc(t: ^testing.T) {
	resolver, file := open_ahead()
	defer close_ahead(resolver)
	testing.expect_value(t, resolve_all_ahead(resolver, file, -time.Second), len(syntax.tree(file).decls))
	sliced := findings_kept(&resolver.cache)
	_ = sema.names_in(&resolver.session, file, context.temp_allocator)
	testkit.end_resolving(resolver)
	testing.expect_value(t, findings_kept(&resolver.cache), sliced)
	testkit.begin_resolving(resolver)
}

@(test)
half_typed_code_is_resolved_ahead_to_its_end :: proc(t: ^testing.T) {
	resolver, file := open_ahead("=== main.odin\npackage game\n\nfirst :: proc() {\n\tvalue := missing.\n}\n\nsecond ::\n\nthird :: proc() {\n\tfirst(\n")
	defer close_ahead(resolver)
	testing.expect(t, resolve_all_ahead(resolver, file, time.Second) == 1)
}

@(test)
work_ahead_waits_until_requests_give_their_program_back :: proc(t: ^testing.T) {
	resolver, file := open_ahead()
	defer close_ahead(resolver)
	_ = sema.names_in(&resolver.session, file, context.temp_allocator)
	used := resolver.session.program
	token: cancellation.Token
	ahead := sema.begin(&resolver.files, &resolver.cache, &token)
	testing.expect(t, !sema.take_ahead(&ahead, time.Millisecond))
	testing.expect(t, ahead.program == nil)
	sema.end(&resolver.session)
	testing.expect(t, sema.take_ahead(&ahead, time.Millisecond))
	testing.expect(t, ahead.program == used)
	sema.end(&ahead)
	resolver.session = sema.begin(&resolver.files, &resolver.cache, &resolver.token)
}

@(private = "file")
Lender :: struct {
	resolver: ^testkit.Resolver,
	taken:    sync.Sema,
	program:  ^sema.Program,
	token:    cancellation.Token,
}

@(private = "file")
hold_until_cancelled :: proc(lender: ^Lender) {
	files := snapshot.begin_files(lender.resolver.view)
	defer snapshot.end_files(&files)
	session := sema.begin(&files, &lender.resolver.cache, &lender.token)
	assert(sema.take_ahead(&session))
	lender.program = session.program
	sync.post(&lender.taken)
	started := time.tick_now()
	for !cancellation.is_cancelled(&lender.token) && time.tick_since(started) < 2 * time.Second {
		thread.yield()
	}
	time.sleep(5 * time.Millisecond)
	sema.end(&session)
}

@(test)
a_request_stops_work_ahead_and_takes_over_its_program :: proc(t: ^testing.T) {
	resolver, file := open_ahead()
	defer close_ahead(resolver)
	lender := Lender{resolver = resolver}
	worker := thread.create_and_start_with_poly_data(&lender, hold_until_cancelled, context)
	defer thread.destroy(worker)
	sync.wait(&lender.taken)
	_ = sema.names_in(&resolver.session, file, context.temp_allocator)
	testing.expect(t, resolver.session.program == lender.program)
	testing.expect(t, cancellation.is_cancelled(&lender.token))
}
