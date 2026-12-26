package unit_tests

import "../../src/machine"
import "../testkit"
import "core:testing"
import "core:time"

@(private = "file")
GIGABYTE :: 1 << 30
@(private = "file")
MEGABYTE :: 1 << 20

@(private = "file")
caches_of :: proc(limits: machine.Limits) -> int {
	return limits.packages + limits.files + limits.tables
}

@(test)
caches_take_an_eighth_of_a_computer_with_plenty_of_memory :: proc(t: ^testing.T) {
	for expected in ([][2]int{{2 * GIGABYTE, 512 * MEGABYTE}, {8 * GIGABYTE, GIGABYTE}, {32 * GIGABYTE, 4 * GIGABYTE}, {256 * GIGABYTE, 4 * GIGABYTE}}) {
		caches := caches_of(machine.limits_for(expected[0], .Plenty))
		testing.expectf(t, abs(caches - expected[1]) < MEGABYTE, "%d bytes for a computer with %d", caches, expected[0])
	}
}

@(test)
limits_shrink_with_the_pressure :: proc(t: ^testing.T) {
	for total in ([]int{0, GIGABYTE, 16 * GIGABYTE}) {
		plenty, low, critical := machine.limits_for(total, .Plenty), machine.limits_for(total, .Low), machine.limits_for(total, .Critical)
		testing.expect(t, caches_of(plenty) > caches_of(low))
		testing.expect(t, caches_of(low) < 300 * MEGABYTE)
		testing.expect_value(t, caches_of(critical), 0)
		testing.expect(t, plenty.compilers > low.compilers)
		testing.expect_value(t, low.compilers, 1)
		testing.expect_value(t, critical.compilers, 1)
	}
}

@(test)
an_unknown_computer_gets_fixed_limits :: proc(t: ^testing.T) {
	limits := machine.limits_for(0, .Unknown)
	testing.expect_value(t, limits.packages, 512 * MEGABYTE)
	testing.expect_value(t, limits.files, 256 * MEGABYTE)
	testing.expect_value(t, limits.tables, 64 * MEGABYTE)
}

@(test)
pressure_rises_at_once_and_falls_after_calm_seconds :: proc(t: ^testing.T) {
	Step :: struct {
		second:             int,
		measured, expected: machine.Pressure,
	}
	settled: machine.Settled
	start := time.tick_now()
	steps := []Step {
		{0, .Plenty, .Plenty},
		{1, .Low, .Low},
		{2, .Plenty, .Low},
		{20, .Low, .Low},
		{45, .Plenty, .Low},
		{46, .Critical, .Critical},
		{70, .Low, .Critical},
		{77, .Low, .Low},
		{80, .Unknown, .Low},
		{120, .Plenty, .Plenty},
		{121, .Critical, .Critical},
		{130, .Low, .Critical},
		{150, .Low, .Critical},
		{151, .Plenty, .Low},
		{180, .Plenty, .Low},
		{181, .Plenty, .Plenty},
	}
	for step in steps {
		pressure := machine.settle(&settled, step.measured, time.tick_add(start, time.Duration(step.second) * time.Second))
		testing.expectf(t, pressure == step.expected, "%v after %d seconds, not %v", pressure, step.second, step.expected)
	}
}

@(test)
available_memory_tells_the_pressure :: proc(t: ^testing.T) {
	Case :: struct {
		total, available: int,
		expected:         machine.Pressure,
	}
	for test in ([]Case {
			{0, 0, .Unknown},
			{8 * GIGABYTE, 4 * GIGABYTE, .Plenty},
			{8 * GIGABYTE, 900 * MEGABYTE, .Low},
			{8 * GIGABYTE, 300 * MEGABYTE, .Critical},
			{128 * GIGABYTE, 3 * GIGABYTE, .Plenty},
			{128 * GIGABYTE, GIGABYTE, .Low},
		}) {
		testing.expect_value(t, machine.pressure_of({test.total, test.available}), test.expected)
	}
}

@(test)
memory_is_read_from_the_kernels_report :: proc(t: ^testing.T) {
	report := "MemTotal:       16384000 kB\nMemFree:          200000 kB\nMemAvailable:    8192000 kB\nSwapTotal:             0 kB\n"
	testing.expect_value(t, machine.parse_memory_report(report), machine.Memory{16384000 << 10, 8192000 << 10})
	testing.expect_value(t, machine.parse_memory_report("MemTotal: 16 kB\n"), machine.Memory{})
	testing.expect_value(t, machine.parse_memory_report("MemTotal: many kB\nMemAvail"), machine.Memory{})
}

@(test)
the_tightest_container_around_the_server_counts :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	computer := machine.Memory{64 * GIGABYTE, 32 * GIGABYTE}
	testing.expect_value(t, machine.within_containers(computer, directory, "0::/box/inner\n"), computer)

	testkit.write_file(directory, "box/memory.max", "1073741824\n")
	testkit.write_file(directory, "box/memory.current", "1063741824\n")
	testkit.write_file(directory, "box/memory.stat", "anon 5\nfile 9\ninactive_file 3000000\nactive_file 2000000\n")
	testkit.write_file(directory, "box/inner/memory.max", "max\n")
	testkit.write_file(directory, "box/inner/memory.current", "4096\n")
	expected := machine.Memory{GIGABYTE, 14_000_000}
	testing.expect_value(t, machine.within_containers(computer, directory, "0::/box/inner\n"), expected)
	testing.expect_value(t, machine.within_containers(computer, directory, "0::/\n"), computer)
	testing.expect_value(t, machine.within_containers(computer, directory, "4:memory:/box\n"), computer)
}

@(test)
a_discharging_battery_means_that_no_cable_is_plugged_in :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testing.expect_value(t, machine.power_in(directory), machine.Power.Plugged_In)

	testkit.write_file(directory, "mouse/type", "Battery\n")
	testkit.write_file(directory, "mouse/scope", "Device\n")
	testkit.write_file(directory, "mouse/status", "Discharging\n")
	testing.expect_value(t, machine.power_in(directory), machine.Power.Plugged_In)

	testkit.write_file(directory, "BAT0/type", "Battery\n")
	testkit.write_file(directory, "BAT0/status", "Discharging\n")
	testing.expect_value(t, machine.power_in(directory), machine.Power.Battery)

	testkit.write_file(directory, "AC/type", "Mains\n")
	testkit.write_file(directory, "AC/online", "1\n")
	testing.expect_value(t, machine.power_in(directory), machine.Power.Plugged_In)
}

@(test)
this_computer_tells_its_memory_and_power :: proc(t: ^testing.T) {
	reading := machine.THIS.read(nil)
	when ODIN_OS == .Darwin || ODIN_OS == .Linux || ODIN_OS == .Windows {
		testing.expect(t, reading.total_memory > 256 * MEGABYTE)
		testing.expect(t, reading.pressure != .Unknown)
		testing.expect(t, reading.power != .Unknown)
	}
}

@(test)
a_named_pressure_replaces_the_measured_one :: proc(t: ^testing.T) {
	measured := machine.THIS.read(nil)
	for expected in ([]struct {
			name:     string,
			pressure: machine.Pressure,
		}{{"plenty", .Plenty}, {"low", .Low}, {"critical", .Critical}}) {
		reader := machine.reader_with(expected.name)
		reading := reader.read(reader.data)
		testing.expect_value(t, reading.pressure, expected.pressure)
		testing.expect_value(t, reading.total_memory, measured.total_memory)
		testing.expect_value(t, reader.interval, machine.THIS.interval)
	}
}

@(test)
an_unknown_pressure_changes_nothing :: proc(t: ^testing.T) {
	for name in ([]string{"", "LOW", "much"}) {
		testing.expect(t, machine.reader_with(name) == machine.THIS, name)
	}
}
