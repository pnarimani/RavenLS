package unit_tests

import "../../src/arenas"
import "../../src/files"
import "../../src/machine"
import "../../src/sema"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:testing"

@(test)
reading_many_files_stays_within_the_budget :: proc(t: ^testing.T) {
	BUDGET :: 64 << 20
	COUNT :: 10_000

	temporary, error := os.make_directory_temp("", "ravenls-account-*", context.temp_allocator)
	testing.expect(t, error == nil)
	directory := workspace.canonical_path(temporary, context.temp_allocator)
	defer os.remove_all(directory)
	paths := make([]string, COUNT, context.temp_allocator)
	for &path, i in paths {
		path = testkit.path_in(directory, fmt.tprintf("file_%d.odin", i), context.temp_allocator)
		testing.expect(t, os.write_entire_file(path, "package game\n") == nil)
	}

	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	store: files.Store
	files.init_store(&store, &pool, 1 << 40)
	defer files.destroy_store(&store)
	account: machine.Account
	machine.set_budget(&account, BUDGET)
	files.charge_to(&store, &account)
	root := files.create_root(&store)
	defer files.release(root)

	largest := 0
	for path in paths {
		file, result := files.read(root, path)
		testing.expect_value(t, result, files.Read_Result.Ok)
		largest = max(largest, syntax.memory_of(file))
		syntax.release(file)
		testing.expect(t, machine.total_used(&account) <= BUDGET + largest)
	}
	testing.expect(t, machine.used_by(&account, .File) > BUDGET / 2)
}

@(test)
memory_is_taken_back_in_the_order_of_the_evictors_until_within_budget :: proc(t: ^testing.T) {
	Cached :: struct {
		account: ^machine.Account,
		kind:    machine.Kind,
		held:    int,
		calls:   ^[dynamic]machine.Kind,
	}

	evict :: proc(data: rawptr, excess: int) -> int {
		cached := (^Cached)(data)
		append(cached.calls, cached.kind)
		freed := min(excess, cached.held)
		cached.held -= freed
		machine.charge(cached.account, cached.kind, -freed)
		return freed
	}

	account: machine.Account
	calls: [dynamic]machine.Kind
	defer delete(calls)
	caches: [3]Cached
	for kind, i in ([]machine.Kind{.File, .Table, .Program}) {
		caches[i] = {&account, kind, 10, &calls}
		account.evictors[kind] = {&caches[i], evict}
		machine.charge(&account, kind, 10)
	}
	machine.charge(&account, .Index, 5)
	machine.set_budget(&account, 20)

	machine.balance(&account)

	testing.expect_value(t, machine.total_used(&account), 20)
	testing.expect_value(t, len(calls), 2)
	testing.expect_value(t, caches[0].held, 0)
	testing.expect_value(t, caches[1].held, 5)
	testing.expect_value(t, caches[2].held, 10)
}

@(test)
tables_and_idle_programs_are_given_back_when_the_budget_shrinks :: proc(t: ^testing.T) {
	temporary, error := os.make_directory_temp("", "ravenls-account-*", context.temp_allocator)
	testing.expect(t, error == nil)
	directory := workspace.canonical_path(temporary, context.temp_allocator)
	defer os.remove_all(directory)
	testing.expect(t, os.write_entire_file(testkit.path_in(directory, "game.odin", context.temp_allocator), "package game\nWIDTH :: 1\nrender :: proc() -> int {return WIDTH}\n") == nil)

	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	account: machine.Account
	machine.set_budget(&account, 1 << 30)
	sema.charge_to(&resolver.cache, &account)
	testkit.end_resolving(resolver)
	testkit.begin_resolving(resolver)
	sema.package_in(&resolver.session, directory)
	testkit.end_resolving(resolver)
	tables := machine.used_by(&account, .Table)
	programs := machine.used_by(&account, .Program)

	machine.set_budget(&account, 0)
	machine.balance(&account)

	testing.expect(t, tables > 0 && programs > 0)
	testing.expect(t, machine.used_by(&account, .Program) < programs)
	testing.expect_value(t, machine.used_by(&account, .Table), 0)
	testkit.begin_resolving(resolver)
}

@(test)
files_that_were_held_are_given_back_by_a_later_balance :: proc(t: ^testing.T) {
	temporary, error := os.make_directory_temp("", "ravenls-account-*", context.temp_allocator)
	testing.expect(t, error == nil)
	directory := workspace.canonical_path(temporary, context.temp_allocator)
	defer os.remove_all(directory)
	path := testkit.path_in(directory, "held.odin", context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, "package game\n") == nil)

	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	store: files.Store
	files.init_store(&store, &pool, 1 << 30)
	defer files.destroy_store(&store)
	account: machine.Account
	files.charge_to(&store, &account)
	root := files.create_root(&store)
	defer files.release(root)

	file, _ := files.read(root, path)
	machine.balance(&account)
	held := machine.used_by(&account, .File)
	syntax.release(file)
	machine.reclaim(&account)

	testing.expect(t, held > 0)
	testing.expect_value(t, machine.used_by(&account, .File), 0)
}

@(private = "file")
Stuck :: struct {
	calls, largest: int,
}

@(private = "file")
free_nothing :: proc(data: rawptr, excess: int) -> int {
	stuck := (^Stuck)(data)
	stuck.calls += 1
	stuck.largest = max(stuck.largest, excess)
	return 0
}

@(test)
eviction_that_cannot_reach_the_budget_waits_for_more_memory_before_trying_again :: proc(t: ^testing.T) {
	stuck: Stuck
	account: machine.Account
	account.evictors[.File] = {&stuck, free_nothing}
	machine.set_budget(&account, 64 << 20)
	machine.charge(&account, .File, 65 << 20)

	machine.balance(&account)
	machine.charge(&account, .File, 1 << 10)
	machine.balance(&account)
	testing.expect_value(t, stuck.calls, 1)

	machine.charge(&account, .File, 32 << 20)
	machine.balance(&account)
	testing.expect_value(t, stuck.calls, 2)

	machine.reclaim(&account)
	testing.expect_value(t, stuck.calls, 3)
}

@(test)
a_worker_takes_back_only_so_much_at_once :: proc(t: ^testing.T) {
	stuck: Stuck
	account: machine.Account
	account.evictors[.File] = {&stuck, free_nothing}
	machine.set_budget(&account, 1 << 20)
	machine.charge(&account, .File, 1 << 30)

	machine.balance(&account)

	testing.expect_value(t, stuck.largest, machine.MOST_AT_ONCE)
}

@(test)
an_index_larger_than_the_budget_leaves_the_caches_some_room :: proc(t: ^testing.T) {
	stuck: Stuck
	account: machine.Account
	account.evictors[.File] = {&stuck, free_nothing}
	machine.set_budget(&account, 64 << 20)
	machine.charge(&account, .Index, 100 << 20)
	machine.charge(&account, .File, 8 << 20)

	machine.balance(&account)

	testing.expect_value(t, stuck.calls, 0)
}

@(test)
file_arenas_beyond_the_most_allowed_are_given_back_within_the_budget :: proc(t: ^testing.T) {
	temporary, error := os.make_directory_temp("", "ravenls-account-*", context.temp_allocator)
	testing.expect(t, error == nil)
	directory := workspace.canonical_path(temporary, context.temp_allocator)
	defer os.remove_all(directory)

	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	store: files.Store
	files.init_store(&store, &pool, 1 << 30)
	defer files.destroy_store(&store)
	store.most_arenas = 4
	account: machine.Account
	machine.set_budget(&account, 1 << 30)
	files.charge_to(&store, &account)
	root := files.create_root(&store)
	defer files.release(root)

	paths: [20]string
	for &path, i in paths {
		path = testkit.path_in(directory, fmt.tprintf("file_%d.odin", i), context.temp_allocator)
		testing.expect(t, os.write_entire_file(path, "package game\n") == nil)
	}
	for path in paths {
		file, result := files.read(root, path)
		testing.expect_value(t, result, files.Read_Result.Ok)
		syntax.release(file)
	}

	testing.expect(t, arenas.live_count(&pool) <= 5)
}
