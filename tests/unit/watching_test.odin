package unit_tests

import "../../src/features"
import "../../src/lsp"
import "../../src/machine"
import "../../src/request"
import "../../src/sema"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
Memory_In_Use :: struct {
	files, packages, file_budget, package_budget: int,
	tables, table_memory: int,
	own_findings: int,
}

@(private = "file")
tell_memory :: proc(ctx: ^request.Context, params: struct {}) -> Memory_In_Use {
	return {workspace.loaded_memory(ctx.view.sources), sema.idle_memory(ctx.resolver.cache), workspace.source_budget(ctx.view.sources), sema.room_in(ctx.resolver.cache), sema.remembered_tables(ctx.resolver.cache), sema.remembered_declarations(ctx.resolver.cache), findings_in_own_packages(ctx.resolver.cache)}
}

@(private = "file")
findings_in_own_packages :: proc(cache: ^sema.Cache) -> (count: int) {
	sync.guard(&cache.mutex)
	for program in cache.idle {
		for _, package_ in program.packages {
			if package_.is_loaded && !package_.is_library {
				count += len(package_.memo)
			}
		}
	}
	return
}

@(private = "file")
search_and_tell_memory :: proc(ctx: ^request.Context, params: struct {}) -> Memory_In_Use {
	return tell_memory(ctx, params) if request.take_turn(ctx) else {}
}

@(private = "file")
is_holding, may_finish: sync.Sema

@(private = "file")
hold_packages :: proc(ctx: ^request.Context, params: struct {}) -> bool {
	for path in ([]string{"core:strings", "vendor:raylib"}) {
		directory, _ := workspace.resolve_import(ctx.view.settings, "", path, context.temp_allocator)
		sema.package_in(&ctx.resolver, directory)
	}
	sync.post(&is_holding)
	sync.wait(&may_finish)
	return true
}

@(private = "file")
is_read_for_windows :: proc(ctx: ^request.Context, params: struct {}) -> bool {
	configuration, _ := workspace.configuration_for(ctx.view.settings, "window_windows.odin", nil)
	request.reconfigure(ctx, configuration)
	directory, _ := workspace.resolve_import(ctx.view.settings, "", "vendor:raylib", context.temp_allocator)
	cache := ctx.resolver.cache
	sync.guard(&cache.mutex)
	for program in cache.idle {
		if package_, is_known := program.packages[directory]; is_known && package_.is_loaded && program.settings == ctx.view.settings {
			return true
		}
	}
	return false
}

@(private = "file")
METHODS := []request.Method{request.method("test/readForWindows", is_read_for_windows), request.method("test/memory", tell_memory), request.method("test/searchMemory", search_and_tell_memory), request.method("test/holdPackages", hold_packages)}

@(private = "file")
Simulated :: struct {
	pressure: machine.Pressure,
}

@(private = "file")
options_for :: proc(simulated: ^Simulated) -> testkit.Options {
	options := testkit.default_options()
	options.features = slice.concatenate([][]request.Feature{features.ALL, {{methods = METHODS}}}, context.temp_allocator)
	options.odin_root = testkit.fixture_root(context.temp_allocator)
	options.reader = {
		data = simulated,
		read = proc(data: rawptr) -> machine.Reading {
			return {32 << 30, sync.atomic_load(&(^Simulated)(data).pressure), .Battery}
		},
		interval = 2 * time.Millisecond,
	}
	return options
}

@(private = "file")
memory_in :: proc(client: ^testkit.Client, method := "test/memory") -> Memory_In_Use {
	memory, _ := testkit.request_result(client, method, struct {}{}, Memory_In_Use)
	return memory
}

@(private = "file")
wait_for_memory :: proc(client: ^testkit.Client, is_expected: proc(memory: Memory_In_Use) -> bool, loc := #caller_location) {
	started := time.tick_now()
	memory: Memory_In_Use
	for time.tick_since(started) < 20 * time.Second {
		memory = memory_in(client)
		if is_expected(memory) {
			return
		}
		time.sleep(2 * time.Millisecond)
	}
	testing.expectf(client.t, false, "the memory stays at %v", memory, loc = loc)
}

@(private = "file")
CODE :: "package game\n\nimport \"core:strings\"\nimport \"vendor:raylib\"\n\nmain :: proc() {\n\tstrings.split(\"\", \"\")\n}\n"

@(private = "file")
open_code :: proc(t: ^testing.T, simulated: ^Simulated) -> ^testkit.Client {
	client := connect(t, CODE, options_for(simulated))
	testkit.open_document(client, "main.odin", CODE)
	return client
}

@(private = "file")
ask_for_hover :: proc(client: ^testkit.Client) {
	id := testkit.send_request(client, "textDocument/hover", lsp.Text_Document_Position_Params{{testkit.uri_in(client, "main.odin")}, {6, 11}})
	_, answered := testkit.wait_for_answer(client, id)
	testing.expect(client.t, answered)
}

@(test)
packages_that_an_opened_file_imports_are_loaded_without_a_request :: proc(t: ^testing.T) {
	simulated := Simulated{.Plenty}
	client := open_code(t, &simulated)
	defer testkit.disconnect(client)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory.files > 0 && memory.packages > 0
	})
}

@(test)
names_in_an_opened_file_are_resolved_without_a_request :: proc(t: ^testing.T) {
	simulated := Simulated{.Plenty}
	client := open_code(t, &simulated)
	defer testkit.disconnect(client)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory.own_findings > 0
	})
}

@(test)
names_in_an_opened_half_typed_file_are_resolved_without_a_request :: proc(t: ^testing.T) {
	HALF_TYPED :: "package game\n\nimport \"core:strings\"\n\nmain :: proc() {\n\tparts := strings.split(\"\", \"\")\n\tparts.\n}\n\nnext ::\n"
	simulated := Simulated{.Plenty}
	client := connect(t, HALF_TYPED, options_for(&simulated))
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", HALF_TYPED)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory.own_findings > 0
	})
}

@(test)
a_file_changed_before_its_names_were_looked_up_is_left_to_the_requests :: proc(t: ^testing.T) {
	simulated := Simulated{.Plenty}
	client := connect(t, CODE, options_for(&simulated))
	defer testkit.disconnect(client)
	id := testkit.send_request(client, "test/holdPackages", struct {}{})
	sync.wait(&is_holding)
	testkit.open_document(client, "main.odin", CODE)
	time.sleep(50 * time.Millisecond)
	testkit.change_document(client, "main.odin", strings.concatenate({CODE, "\nnext :: proc() {}\n"}, context.temp_allocator))
	_ = memory_in(client)
	time.sleep(3 * sema.AHEAD_PATIENCE)
	sync.post(&may_finish)
	_, answered := testkit.wait_for_answer(client, id)
	testing.expect(t, answered)
	for _ in 0 ..< 50 {
		testing.expect_value(t, memory_in(client).own_findings, 0)
		time.sleep(2 * time.Millisecond)
	}
}

@(test)
nothing_is_loaded_ahead_while_memory_is_low :: proc(t: ^testing.T) {
	simulated := Simulated{.Low}
	client := open_code(t, &simulated)
	defer testkit.disconnect(client)
	for _ in 0 ..< 20 {
		testing.expect_value(t, memory_in(client).files, 0)
		time.sleep(time.Millisecond)
	}
}

@(test)
a_server_gives_memory_back_when_it_becomes_scarce :: proc(t: ^testing.T) {
	simulated := Simulated{.Plenty}
	client := open_code(t, &simulated)
	defer testkit.disconnect(client)
	ask_for_hover(client)
	testing.expect(t, memory_in(client).package_budget > 2 << 30)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory.files > 0 && memory.packages > 0
	})
	sync.atomic_store(&simulated.pressure, .Low)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory.package_budget == 128 << 20 && memory.file_budget == 64 << 20
	})
	sync.atomic_store(&simulated.pressure, .Critical)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory == {}
	})
	ask_for_hover(client)
}

@(test)
memory_that_a_request_held_is_given_back_after_it :: proc(t: ^testing.T) {
	simulated := Simulated{.Plenty}
	client := open_code(t, &simulated)
	defer testkit.disconnect(client)
	id := testkit.send_request(client, "test/holdPackages", struct {}{})
	sync.wait(&is_holding)
	sync.atomic_store(&simulated.pressure, .Critical)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory.file_budget == 0 && memory.package_budget == 0
	})
	time.sleep(50 * time.Millisecond)
	testing.expect(t, memory_in(client).files > 0, "the request holds nothing")
	sync.post(&may_finish)
	_, answered := testkit.wait_for_answer(client, id)
	testing.expect(t, answered)
	wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
		return memory == {}
	})
}

@(test)
a_large_search_gets_more_room_only_while_there_is_plenty :: proc(t: ^testing.T) {
	for pressure in ([]machine.Pressure{.Plenty, .Low}) {
		simulated := Simulated{pressure}
		client := open_code(t, &simulated)
		defer testkit.disconnect(client)
		limits := machine.limits_for(32 << 30, pressure)
		testing.expect_value(t, memory_in(client, "test/searchMemory").file_budget, limits.files_in_search)
		wait_for_memory(client, proc(memory: Memory_In_Use) -> bool {
			return memory.file_budget < 2 << 30
		})
	}
}

@(test)
editing_goes_on_while_the_pressure_changes_all_the_time :: proc(t: ^testing.T) {
	simulated := Simulated{.Plenty}
	client := open_code(t, &simulated)
	defer testkit.disconnect(client)
	pressures := []machine.Pressure{.Low, .Critical, .Plenty}
	for i in 0 ..< 60 {
		sync.atomic_store(&simulated.pressure, pressures[i % len(pressures)])
		testkit.change_document(client, "main.odin", fmt.tprintf("%s\nx_%d := 1\nbroken :: proc( {{\n", CODE, i))
		ask_for_hover(client)
	}
}

@(test)
edits_leave_no_declarations_of_earlier_versions_behind :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	EDITS :: 200
	simulated := Simulated{.Plenty}
	client := open_code(t, &simulated)
	defer testkit.disconnect(client)
	code := strings.builder_make()
	strings.write_string(&code, CODE)
	for i in 0 ..< 1_000 {
		fmt.sbprintf(&code, "\nvalue_%d :: proc(count: int) -> int {{\n\treturn count\n}}\n", i)
	}
	testkit.change_document(client, "main.odin", strings.to_string(code))
	ask_for_hover(client)
	before := memory_in(client)
	for i in 0 ..< EDITS {
		testkit.change_document(client, "main.odin", fmt.tprintf("%s\nx_%d := 1\n", strings.to_string(code), i))
		ask_for_hover(client)
	}
	after := memory_in(client)
	testing.expectf(t, after.tables <= before.tables + 1, "%d edits turned %d tables into %d, from %d to %d bytes", EDITS, before.tables, after.tables, before.table_memory, after.table_memory)
}

@(test)
packages_of_a_file_for_another_system_are_loaded_the_way_it_is_built :: proc(t: ^testing.T) {
	simulated := Simulated{.Plenty}
	options := options_for(&simulated)
	options.settings = `"target": "darwin_arm64"`
	client := connect(t, "=== window_windows.odin\npackage game\n", options)
	defer testkit.disconnect(client)
	testkit.open_document(client, "window_windows.odin", "package game\n\nimport \"vendor:raylib\"\n\ntitle :: proc() -> raylib.Color { return {} }\n")
	started := time.tick_now()
	is_loaded := false
	for !is_loaded && time.tick_since(started) < 20 * time.Second {
		is_loaded, _ = testkit.request_result(client, "test/readForWindows", struct {}{}, bool)
		time.sleep(2 * time.Millisecond)
	}
	testing.expect(t, is_loaded)
}
