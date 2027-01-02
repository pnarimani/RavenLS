package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "base:runtime"
import "core:mem"
import "core:os"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

@(private = "file")
SHARED_PROJECT :: `
=== main.odin
package game

import "render"

main :: proc() {
	width := render.WIDTH
}
=== arguments.odin
package game

import "base:runtime"
import "core:mem"
import "core:os"

arguments :: proc() -> []string {
	return os.args
}
=== render/render.odin
package render

WIDTH :: 1
`

@(private = "file")
Shared :: struct {
	directory: string,
	resolver:  ^testkit.Resolver,
}

@(private = "file")
open_shared :: proc() -> Shared {
	files, _ := testkit.parse_project(SHARED_PROJECT)
	directory := testkit.create_directory(files)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	return {directory, testkit.open_resolver(directory)}
}

@(private = "file")
close_shared :: proc(shared: Shared) {
	testkit.close_resolver(shared.resolver)
	testkit.remove_directory(shared.directory)
}

@(private = "file")
symbol_named :: proc(shared: Shared, session: ^sema.Session, directory, name: string) -> ^sema.Symbol {
	path := shared.resolver.directory if directory == "" else testkit.path_in(shared.resolver.directory, directory, context.temp_allocator)
	for symbol in sema.names_in_package(session, sema.package_in(session, path), context.temp_allocator) {
		if symbol.name == name {
			sema.type_of(session, symbol)
			return symbol
		}
	}
	return nil
}

@(private = "file")
restart :: proc(shared: Shared) {
	testkit.end_resolving(shared.resolver)
	testkit.begin_resolving(shared.resolver)
}

@(test)
requests_share_what_earlier_ones_resolved :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	session := &shared.resolver.session
	first := symbol_named(shared, session, "", "main")
	restart(shared)
	testing.expect(t, first != nil && first == symbol_named(shared, session, "", "main"))
}

@(test)
changes_to_a_dependency_reach_the_packages_that_use_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	resolver := shared.resolver
	session := &resolver.session

	width_of :: proc(resolver: ^testkit.Resolver) -> string {
		file := snapshot.hold_file(&resolver.held, testkit.path_in(resolver.directory, "main.odin"))
		type := sema.type_between(&resolver.session, file, WIDTH_START, WIDTH_START + len("render.WIDTH"))
		return sema.text_of_type(&resolver.session, type)
	}
	WIDTH_START :: len("package game\n\nimport \"render\"\n\nmain :: proc() {\n\twidth := ")

	testing.expect_value(t, width_of(resolver), "untyped integer")
	strings_before := sema.package_in(session, testkit.path_in(ODIN_ROOT, "core/strings"))
	text := "package render\n\nWIDTH :: \"wide\"\n"
	testing.expect(t, os.write_entire_file(testkit.path_in(resolver.directory, "render/render.odin"), text) == nil)
	testkit.end_resolving(resolver)
	testkit.report_changes(resolver, testkit.path_in(resolver.directory, "render/render.odin"))
	testkit.begin_resolving(resolver)
	restart(shared)
	testing.expect_value(t, width_of(resolver), "untyped string")
	testing.expect(t, sema.package_in(session, testkit.path_in(ODIN_ROOT, "core/strings")) == strings_before)
}

@(test)
files_held_in_temporary_memory_outlive_the_check_of_a_changed_package :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	resolver := shared.resolver
	testing.expect(t, symbol_named(shared, &resolver.session, "render", "WIDTH") != nil)
	render := testkit.path_in(resolver.directory, "render/render.odin")
	main := testkit.path_in(resolver.directory, "main.odin")
	testing.expect(t, os.write_entire_file(render, "package render\n\nWIDTH :: 2\n") == nil)
	testkit.end_resolving(resolver)
	testkit.report_changes(resolver, render)
	testkit.begin_resolving(resolver)

	files := snapshot.begin_files(resolver.view, context.temp_allocator)
	defer snapshot.end_files(&files)
	session := sema.begin(&files, &resolver.cache, &resolver.token)
	defer sema.end(&session)
	testing.expect(t, symbol_named(shared, &session, "render", "WIDTH") != nil)
	held := snapshot.hold_file(&files, render)
	overwritten := make([]byte, 64 * mem.Kilobyte, context.temp_allocator)
	for &byte_ in overwritten {
		byte_ = 0xAA
	}

	testing.expect(t, snapshot.hold_file(&files, render) == held)
	testing.expect(t, snapshot.hold_file(&files, main) != nil)
}

@(test)
programs_give_their_memory_back :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	resolver := shared.resolver
	symbol_named(shared, &resolver.session, "", "main")
	testing.expect(t, arenas.live_count(&resolver.cache.programs) > 1)
	resolver.cache.budget = 0
	restart(shared)
	testing.expect_value(t, len(resolver.cache.idle), 1)
	sema.forget_programs(&resolver.cache)
	testing.expect_value(t, arenas.live_count(&resolver.cache.programs), 0)
}

@(test)
requests_on_several_threads_agree :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)

	Work :: struct {
		shared: Shared,
		found:  int,
	}
	work := Work {
		shared = shared,
	}
	threads: [6]^thread.Thread
	for &worker in threads {
		worker = thread.create_and_start_with_poly_data(&work, proc(work: ^Work) {
			resolver := work.shared.resolver
			for _ in 0 ..< 20 {
				files := snapshot.begin_files(resolver.view)
				session := sema.begin(&files, &resolver.cache, &resolver.token)
				if symbol := symbol_named(work.shared, &session, "render", "WIDTH"); symbol != nil && symbol.value == sema.Value(i128(1)) {
					sync.atomic_add(&work.found, 1)
				}
				sema.end(&session)
				snapshot.end_files(&files)
				free_all(context.temp_allocator)
			}
		})
	}
	for worker in threads {
		thread.join(worker)
		thread.destroy(worker)
	}
	testing.expect_value(t, work.found, 120)
}

@(private = "file")
names_known_in_fmt :: proc(shared: Shared) -> (count: int) {
	resolver := shared.resolver
	file := snapshot.hold_file(&resolver.held, testkit.path_in(ODIN_ROOT, "core/fmt/fmt.odin"))
	for name in sema.names_in(&resolver.session, file) {
		count += int(name.symbol != nil)
	}
	return
}

@(test)
cancelled_requests_stop_early :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	cancellation.cancel(&shared.resolver.token)
	testing.expect(t, names_known_in_fmt(shared) < 500)
}

@(test)
requests_cancelled_midway_leave_no_wrong_answers :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	undisturbed := open_shared()
	defer close_shared(undisturbed)
	expected := names_known_in_fmt(undisturbed)
	testing.expect(t, expected > 5_000)

	shared := open_shared()
	defer close_shared(shared)
	for delay in 1 ..= 30 {
		Cancelling :: struct {
			token: ^cancellation.Token,
			delay: time.Duration,
		}
		cancelling := Cancelling{&shared.resolver.token, time.Duration(delay) * 300 * time.Microsecond}
		canceller := thread.create_and_start_with_poly_data(&cancelling, proc(cancelling: ^Cancelling) {
			time.sleep(cancelling.delay)
			cancellation.cancel(cancelling.token)
		})
		names_known_in_fmt(shared)
		thread.join(canceller)
		thread.destroy(canceller)
		shared.resolver.token = {}
		restart(shared)
	}
	testing.expect_value(t, names_known_in_fmt(shared), expected)
}

@(test)
programs_stay_within_their_budget :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	programs := &shared.resolver.cache.programs
	visit_packages(shared)
	roomy := arenas.live_count(programs)
	shared.resolver.cache.budget = 1 << 20
	visit_packages(shared)
	testing.expect(t, arenas.live_count(programs) < roomy)
}

@(test)
a_full_cache_keeps_what_the_last_request_builds_on :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	shared.resolver.cache.budget = 1 << 20
	session := &shared.resolver.session
	file := testkit.path_in(shared.resolver.directory, "arguments.odin")
	sema.names_in(session, snapshot.hold_file(&shared.resolver.held, file))
	project := sema.package_in(session, shared.resolver.directory)
	for _ in 0 ..< 3 {
		restart(shared)
		testing.expect(t, project.is_loaded)
		symbol_named(shared, session, "", "main")
	}
}

@(test)
a_lower_limit_gives_packages_back_without_a_request :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	cache := &shared.resolver.cache
	second: Second_Request
	begin_second_request(shared, &second)
	read_library(&second.session, "vendor/raylib")
	visit_packages(shared)
	end_second_request(&second)
	testkit.end_resolving(shared.resolver)
	testing.expect_value(t, len(cache.idle), 2)
	roomy := sema.idle_memory(cache)

	sema.limit_cache(cache, 6 << 20, 64 << 10, 1)
	testing.expect_value(t, sema.idle_memory(cache), roomy)
	sema.trim_cache(cache)
	testing.expect_value(t, len(cache.idle), 1)
	testing.expect(t, sema.idle_memory(cache) > 0)
	testing.expect(t, sema.idle_memory(cache) <= 6 << 20)
	testing.expect(t, sema.remembered_declarations(cache) <= 64 << 10)

	sema.limit_cache(cache, 0, 0, 1)
	sema.trim_cache(cache)
	testing.expect_value(t, sema.idle_memory(cache), 0)
	testing.expect_value(t, sema.remembered_declarations(cache), 0)
	testkit.begin_resolving(shared.resolver)
	testing.expect(t, symbol_named(shared, &shared.resolver.session, "", "main") != nil)
}

@(test)
one_huge_request_does_not_fill_the_cache :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	cache := &shared.resolver.cache
	directory := testkit.path_in(ODIN_ROOT, "core/fmt")
	resolve_fmt :: proc(shared: Shared, directory: string) -> ^sema.Package {
		session := &shared.resolver.session
		sema.names_in(session, snapshot.hold_file(&shared.resolver.held, testkit.path_in(directory, "fmt.odin")))
		package_ := sema.package_in(session, directory)
		restart(shared)
		return package_
	}
	testing.expect(t, resolve_fmt(shared, directory).is_loaded)
	cache.budget = 1 << 20
	testing.expect(t, !resolve_fmt(shared, directory).is_loaded)
}

@(test)
declarations_of_unused_files_stay_within_their_budget :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	cache := &shared.resolver.cache
	cache.table_budget = 256 << 10
	visit_packages(shared)
	sema.forget_programs(cache)
	testing.expect(t, sema.remembered_declarations(cache) > 0)
	testing.expect(t, sema.remembered_declarations(cache) <= cache.table_budget)
}

@(test)
declarations_are_counted_as_soon_as_they_are_remembered :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	session := &shared.resolver.session
	sema.names_in_package(session, sema.package_in(session, shared.resolver.directory))
	testing.expect(t, sema.remembered_declarations(&shared.resolver.cache) > 1 << 10)
}

@(private = "file")
visit_packages :: proc(shared: Shared) {
	session := &shared.resolver.session
	for directory in ([]string{"core/strings", "core/fmt", "core/net", "core/os", "vendor/raylib"}) {
		sema.names_in_package(session, sema.package_in(session, testkit.path_in(ODIN_ROOT, directory)))
		restart(shared)
	}
}

@(test)
unloaded_packages_and_closed_caches_leave_no_memory_behind :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	resolver := shared.resolver
	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracker)
	cache: sema.Cache
	sema.init_cache(&cache, budget = 0, allocator = mem.tracking_allocator(&tracker))

	files := snapshot.begin_files(resolver.view)
	session := sema.begin(&files, &cache, &resolver.token)
	file := snapshot.hold_file(&files, testkit.path_in(resolver.directory, "main.odin"))
	testing.expect(t, len(sema.names_in(&session, file)) > 0)
	sema.end(&session)
	snapshot.end_files(&files)

	testing.expect_value(t, arenas.live_count(&cache.tables), len(cache.known))
	cache.table_budget = 0
	sema.destroy_cache(&cache)
	testing.expect_value(t, tracker.current_memory_allocated, 0)
	for _, leaked in tracker.allocation_map {
		testing.expectf(t, false, "%v leaks %d bytes", leaked.location, leaked.size)
	}
}

@(test)
an_unreadable_file_does_not_make_its_package_load_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	secret := testkit.path_in(shared.resolver.directory, "a_secret.odin")
	testkit.write_file(shared.resolver.directory, "a_secret.odin", "package game\n\nSECRET :: 1\n")
	lock, lock_error := testkit.make_unreadable(secret)
	testing.expect_value(t, lock_error, nil)
	session := &shared.resolver.session
	symbol_named(shared, session, "", "main")
	restart(shared)
	testing.expect(t, len(sema.package_in(session, shared.resolver.directory).memo) > 0, "the package was loaded again")
	testing.expect_value(t, testkit.make_readable(lock), nil)
	restart(shared)
	testing.expect(t, symbol_named(shared, session, "", "SECRET") != nil)
}

@(test)
packages_of_earlier_requests_make_room_for_new_ones :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	session := &shared.resolver.session
	shared.resolver.cache.budget = 1 << 20
	strings_package := sema.package_in(session, ODIN_ROOT + "/core/strings")
	testing.expect(t, len(sema.names_in_package(session, strings_package)) > 0)
	restart(shared)
	testing.expect(t, strings_package.is_loaded)
	net_package := sema.package_in(session, ODIN_ROOT + "/core/net")
	names := sema.names_in_package(session, net_package)
	testing.expect(t, !strings_package.is_loaded, "both packages are in memory at the same time")
	testing.expect(t, net_package.is_loaded)
	for symbol in names {
		sema.type_of(session, symbol)
	}
	restart(shared)
	testing.expect(t, len(sema.names_in_package(session, strings_package)) > 0)
}

@(private = "file")
Second_Request :: struct {
	files:   snapshot.Request_Files,
	session: sema.Session,
}

@(private = "file")
begin_second_request :: proc(shared: Shared, request: ^Second_Request) {
	request.files = snapshot.begin_files(shared.resolver.view)
	request.session = sema.begin(&request.files, &shared.resolver.cache, &shared.resolver.token)
}

@(private = "file")
end_second_request :: proc(request: ^Second_Request) {
	sema.end(&request.session)
	snapshot.end_files(&request.files)
}

@(private = "file")
read_library :: proc(session: ^sema.Session, directory: string) {
	sema.names_in_package(session, sema.package_in(session, testkit.path_in(ODIN_ROOT, directory)))
}

@(private = "file")
ROOM_FOR_ONE_LIBRARY :: 4 << 20

@(test)
idle_programs_share_one_budget :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	shared.resolver.cache.budget = ROOM_FOR_ONE_LIBRARY
	second: Second_Request
	begin_second_request(shared, &second)
	read_library(&shared.resolver.session, "vendor/raylib")
	read_library(&second.session, "core/net")
	end_second_request(&second)
	testkit.end_resolving(shared.resolver)
	testing.expect_value(t, len(shared.resolver.cache.idle), 1)
	testkit.begin_resolving(shared.resolver)
}

@(test)
files_that_two_idle_programs_share_count_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	shared.resolver.cache.budget = ROOM_FOR_ONE_LIBRARY
	second: Second_Request
	begin_second_request(shared, &second)
	read_library(&shared.resolver.session, "vendor/raylib")
	read_library(&second.session, "vendor/raylib")
	end_second_request(&second)
	testkit.end_resolving(shared.resolver)
	testing.expect_value(t, len(shared.resolver.cache.idle), 2)
	testkit.begin_resolving(shared.resolver)
}

@(test)
a_growing_request_replaces_idle_programs :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	shared.resolver.cache.budget = ROOM_FOR_ONE_LIBRARY
	symbol_named(shared, &shared.resolver.session, "", "main")
	second: Second_Request
	begin_second_request(shared, &second)
	read_library(&second.session, "vendor/raylib")
	end_second_request(&second)
	testing.expect_value(t, len(shared.resolver.cache.idle), 1)
	read_library(&shared.resolver.session, "core/net")
	read_library(&shared.resolver.session, "core/strings")
	testing.expect_value(t, len(shared.resolver.cache.idle), 0)
}

@(test)
only_the_declarations_used_last_are_kept_for_a_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	resolver := shared.resolver
	cache := &resolver.cache
	names_with :: proc(shared: Shared, file: ^syntax.File) -> int {
		view := snapshot.with_file(shared.resolver.view, file)
		defer snapshot.release(view)
		held := snapshot.begin_files(view)
		defer snapshot.end_files(&held)
		session := new(sema.Session)
		session^ = sema.begin(&held, &shared.resolver.cache, &shared.resolver.token)
		defer sema.end(session)
		return len(sema.names_in(session, file))
	}
	path := testkit.path_in(resolver.directory, "main.odin")
	old := syntax.create(&resolver.documents, path, 1, "package game\n\nfirst :: 1\n")
	new := syntax.create(&resolver.documents, path, 2, "package game\n\nfirst :: 1\nsecond :: 2\n")
	defer syntax.release(old)
	defer syntax.release(new)
	testing.expect_value(t, names_with(shared, old), 1)
	testing.expect(t, old.id in cache.known)
	testing.expect_value(t, names_with(shared, new), 2)
	testing.expect(t, new.id in cache.known && old.id not_in cache.known)
	testing.expect_value(t, names_with(shared, old), 1)
	testing.expect(t, old.id in cache.known && new.id not_in cache.known)
	testing.expect_value(t, names_with(shared, new), 2)
	testing.expect(t, new.id in cache.known && old.id not_in cache.known)
	testing.expect_value(t, len(cache.newest), len(cache.known))
}

@(test)
a_private_cache_takes_the_tables_another_one_has :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	shared := open_shared()
	defer close_shared(shared)
	resolver := shared.resolver
	testing.expect(t, symbol_named(shared, &resolver.session, "render", "WIDTH") != nil)
	known := sema.remembered_tables(&resolver.cache)
	testing.expect(t, known > 0)

	private: sema.Cache
	sema.init_cache(&private, shared = &resolver.cache)
	files := snapshot.begin_files(resolver.view)
	session := sema.begin(&files, &private, &resolver.token)
	testing.expect(t, symbol_named(shared, &session, "render", "WIDTH") != nil)
	testing.expect_value(t, sema.remembered_tables(&private), 0)
	testing.expect(t, symbol_named(shared, &session, "", "arguments") != nil)
	testing.expect(t, sema.remembered_tables(&private) > 0)
	testing.expect_value(t, sema.remembered_tables(&resolver.cache), known)
	sema.end(&session)
	snapshot.end_files(&files)
	sema.destroy_cache(&private)

	testkit.end_resolving(resolver)
	testkit.begin_resolving(resolver)
	testing.expect(t, symbol_named(shared, &resolver.session, "render", "WIDTH") != nil)
}
