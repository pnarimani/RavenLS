package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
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
	path := shared.resolver.directory if directory == "" else testkit.path_in(shared.resolver.directory, directory)
	for symbol in sema.names_in_package(session, sema.package_in(session, path)) {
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
		file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
		type := sema.type_between(&resolver.session, file, WIDTH_START, WIDTH_START + len("render.WIDTH"))
		return sema.text_of_type(&resolver.session, type)
	}
	WIDTH_START :: len("package game\n\nimport \"render\"\n\nmain :: proc() {\n\twidth := ")

	testing.expect_value(t, width_of(resolver), "untyped integer")
	strings_before := sema.package_in(session, testkit.path_in(ODIN_ROOT, "core/strings"))
	text := "package render\n\nWIDTH :: \"wide\"\n"
	testing.expect(t, os.write_entire_file(testkit.path_in(resolver.directory, "render/render.odin"), text) == nil)
	restart(shared)
	testing.expect_value(t, width_of(resolver), "untyped string")
	testing.expect(t, sema.package_in(session, testkit.path_in(ODIN_ROOT, "core/strings")) == strings_before)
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
	file := snapshot.hold_file(&resolver.files, testkit.path_in(ODIN_ROOT, "core/fmt/fmt.odin"))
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

@(private = "file")
visit_packages :: proc(shared: Shared) {
	session := &shared.resolver.session
	for directory in ([]string{"core/strings", "core/fmt", "core/net", "core/os", "vendor/raylib"}) {
		sema.names_in_package(session, sema.package_in(session, testkit.path_in(ODIN_ROOT, directory)))
		restart(shared)
	}
}
