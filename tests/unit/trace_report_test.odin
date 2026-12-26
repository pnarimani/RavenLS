package unit_tests

import "../../tools/traces"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:prof/spall"
import "core:strings"
import "core:testing"

@(private = "file")
Step :: struct {
	at:     u64,
	name:   string,
	detail: string,
}

@(private = "file")
Recording :: struct {
	bytes: [dynamic]u8,
}

@(private = "file")
new_recording :: proc() -> (recording: Recording) {
	recording.bytes = make([dynamic]u8, context.temp_allocator)
	header: [size_of(spall.Manual_Stream_Header)]u8
	size := spall._build_stream_header(header[:], 1000)
	append(&recording.bytes, ..header[:size])
	return
}

@(private = "file")
add_thread :: proc(recording: ^Recording, id: u32, name: string, steps: []Step) {
	events := make([dynamic]u8, context.temp_allocator)
	buffer: [spall.BEGIN_EVENT_MAX]u8
	if name != "" {
		append(&events, ..buffer[:spall._build_name_event(buffer[:], name, .Name_Thread)])
	}
	for step in steps {
		size := spall._build_begin(buffer[:], step.name, step.detail, step.at) if step.name != "" else spall._build_end(buffer[:], step.at)
		append(&events, ..buffer[:size])
	}
	header := spall.Manual_Buffer_Header {
		size = u32le(len(events)),
		tid  = u32le(id),
	}
	bytes := transmute([size_of(spall.Manual_Buffer_Header)]u8)header
	append(&recording.bytes, ..bytes[:])
	append(&recording.bytes, ..events[:])
}

@(private = "file")
two_samples :: proc() -> (recording: Recording) {
	recording = new_recording()
	add_thread(&recording, 1, "main", {
		{0, "edit to members", ""},
		{100, "warm-up", ""}, {90_000, "", ""},
		{100_000, "sample", ""}, {102_000, "", ""},
		{200_000, "sample", ""}, {204_000, "", ""},
		{300_000, "", ""},
	})
	add_thread(&recording, 2, "worker", {
		{99_000, "idle", ""}, {100_200, "", ""},
		{100_200, "request: run", "textDocument/completion"},
		{100_300, "sema: visit range", "/game/main.odin"}, {101_700, "", ""},
		{101_800, "completion: candidates", "812"}, {101_800, "", ""},
		{101_900, "", ""},
		{200_100, "request: run", "textDocument/completion"},
		{200_200, "sema: visit range", "/game/main.odin"},
		{200_300, "sema: load package", "/odin/core/os"}, {202_300, "", ""},
		{203_700, "", ""},
		{203_800, "completion: candidates", "900"}, {203_800, "", ""},
		{203_900, "", ""},
	})
	return
}

@(private = "file")
has_samples :: proc(recording: Recording) -> bool {
	return strings.contains(string(recording.bytes[:]), "sample")
}

@(private = "file")
report_on :: proc(t: ^testing.T, recording: Recording, arguments: ..string, other: Maybe(Recording) = nil, loc := #caller_location) -> string {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory({})
	defer testkit.remove_directory(directory)
	given := make([dynamic]string, context.temp_allocator)
	path := fmt.tprintf("%s/first.spall", directory)
	testing.expect(t, os.write_entire_file(path, recording.bytes[:]) == nil, loc = loc)
	append(&given, path)
	append(&given, ..arguments)
	if has_samples(recording) {
		append(&given, "--zone", "sample")
	}
	if second, has_second := other.?; has_second {
		path = fmt.tprintf("%s/second.spall", directory)
		testing.expect(t, os.write_entire_file(path, second.bytes[:]) == nil, loc = loc)
		append(&given, "--against", path)
	}
	answer := traces.run(given[:], context.temp_allocator)
	testing.expect_value(t, answer.problem, "", loc = loc)
	return answer.output
}

@(private = "file")
expect_row :: proc(t: ^testing.T, output, name, expected: string, loc := #caller_location) {
	rest := output
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, name) && strings.has_prefix(line[len(name):], "  ") {
			cells := strings.join(strings.fields(line[len(name):], context.temp_allocator), " ", context.temp_allocator)
			testing.expect_value(t, cells, expected, loc = loc)
			return
		}
	}
	testing.expectf(t, false, "%q is not in\n%s", name, output, loc = loc)
}

@(private = "file")
expect_text_in :: proc(t: ^testing.T, output, text: string, loc := #caller_location) {
	testing.expectf(t, strings.contains(output, text), "%q is not in\n%s", text, output, loc = loc)
}

@(private = "file")
expect_no_text_in :: proc(t: ^testing.T, output, text: string, loc := #caller_location) {
	testing.expectf(t, !strings.contains(output, text), "%q is in\n%s", text, output, loc = loc)
}

@(test)
one_frame_of_a_trace_is_a_hierarchy_of_all_threads_during_it :: proc(t: ^testing.T) {
	output := report_on(t, two_samples(), "--frame", "slowest")
	expect_row(t, output, "sample", "100.0% 100.0% 4.000 4.000 1 4.000")
	expect_row(t, output, "worker", "95.0% 0.0% 3.800 0.000")
	expect_row(t, output, "  request: run", "95.0% 7.5% 3.800 0.300 1 3.800 textDocument/completion")
	expect_row(t, output, "    sema: visit range", "87.5% 37.5% 3.500 1.500 1 3.500 /game/main.odin")
	expect_row(t, output, "      sema: load package", "50.0% 50.0% 2.000 2.000 1 2.000 /odin/core/os")
	expect_row(t, output, "    completion: candidates", "1 = 900")
	expect_no_text_in(t, output, "idle")
}

@(test)
a_zone_counts_only_for_its_time_within_the_frame :: proc(t: ^testing.T) {
	recording := new_recording()
	add_thread(&recording, 1, "main", {{1000, "sample", ""}, {2000, "", ""}})
	add_thread(&recording, 2, "worker", {
		{0, "index: draft file", "early"}, {900, "", ""},
		{950, "index: read sources", ""},
		{960, "index: draft file", "before"}, {1250, "", ""},
		{1900, "index: draft file", "after"}, {5000, "", ""},
		{6000, "", ""},
		{7000, "index: draft file", "late"}, {8000, "", ""},
	})
	output := report_on(t, recording, "--frame", "1")
	expect_row(t, output, "  index: read sources", "100.0% 65.0% 1.000 0.650 1 1.000")
	expect_row(t, output, "    index: draft file", "35.0% 35.0% 0.350 0.350 2 0.250 before")
	expect_no_text_in(t, output, "early")
	expect_no_text_in(t, output, "late")
}

@(test)
all_frames_of_a_trace_show_what_only_the_slow_ones_do :: proc(t: ^testing.T) {
	recording := new_recording()
	add_thread(&recording, 1, "main", {
		{1000, "sample", ""}, {2000, "", ""},
		{3000, "sample", ""}, {4000, "", ""},
		{5000, "sample", ""}, {5500, "sema: load package", "core/os"}, {7500, "", ""}, {8000, "", ""},
	})
	output := report_on(t, recording)
	expect_row(t, output, "all", "3 1.000 3.000 3.000")
	expect_row(t, output, "sample", "1.000 3.000 1.667 1.000 1.0")
	expect_row(t, output, "  sema: load package", "0.000 2.000 0.667 0.667 0.3 core/os")
	expect_text_in(t, output, "slowest: frame 3")
}

@(test)
two_frames_of_a_trace_are_compared_zone_by_zone :: proc(t: ^testing.T) {
	output := report_on(t, two_samples(), "--frame", "slowest", "--against", "1")
	expect_row(t, output, "sample", "2.000 4.000 +2.000 1 1")
	expect_row(t, output, "    sema: visit range", "1.400 3.500 +2.100 1 1 /game/main.odin")
	expect_row(t, output, "      sema: load package", "0.000 2.000 +2.000 0 1 /odin/core/os")
}

@(test)
two_traces_are_compared_by_all_their_frames :: proc(t: ^testing.T) {
	faster := new_recording()
	add_thread(&faster, 1, "main", {{1000, "sample", ""}, {1100, "sema: visit range", ""}, {1600, "", ""}, {2000, "", ""}})
	slower := new_recording()
	add_thread(&slower, 1, "main", {{1000, "sample", ""}, {1100, "sema: visit range", ""}, {2600, "", ""}, {3000, "", ""}})
	output := report_on(t, faster, other = slower)
	expect_row(t, output, "sample", "2.000 1.000 -1.000 2.000 1.000 -1.000")
	expect_row(t, output, "  sema: visit range", "1.500 0.500 -1.000 1.500 0.500 -1.000")
}

@(test)
frames_during_which_the_trace_was_written_are_left_out :: proc(t: ^testing.T) {
	recording := new_recording()
	add_thread(&recording, 1, "main", {{1000, "sample", ""}, {2000, "", ""}, {3000, "sample", ""}, {9000, "", ""}})
	add_thread(&recording, 2, "worker", {{3500, traces.FLUSH, ""}, {4500, "", ""}, {4500, "sema: visit range", ""}, {4600, "", ""}})
	output := report_on(t, recording)
	expect_row(t, output, "all", "1 1.000 1.000 1.000")
	expect_text_in(t, output, "1 left out")
	expect_no_text_in(t, output, traces.FLUSH)
}

@(test)
frames_of_different_kinds_are_not_mixed :: proc(t: ^testing.T) {
	recording := new_recording()
	add_thread(&recording, 1, "worker", {
		{1000, "request: run", "textDocument/hover"}, {2000, "", ""},
		{3000, "request: run", "textDocument/completion"}, {5000, "", ""},
		{6000, "request: run", "textDocument/completionItem"}, {9000, "", ""},
	})
	output := report_on(t, recording)
	expect_row(t, output, "textDocument/hover", "1 1.000 1.000 1.000")
	expect_row(t, output, "textDocument/completion", "1 2.000 2.000 2.000")
	expect_text_in(t, output, "--only")
	output = report_on(t, recording, "--only", "textDocument/completion", "--frame", "slowest")
	expect_row(t, output, "request: run", "100.0% 100.0% 2.000 2.000 1 2.000 textDocument/completion")
	output = report_on(t, recording, "--only", "hover")
	expect_row(t, output, "request: run", "1.000 1.000 1.000 1.000 1.0 textDocument/hover")
}

@(test)
a_trace_without_frames_is_one_hierarchy_of_its_threads :: proc(t: ^testing.T) {
	recording := new_recording()
	add_thread(&recording, 1, "main", {{0, "index: find sources", ""}, {4000, "", ""}})
	for id in u32(2) ..= 3 {
		add_thread(&recording, id, "worker", {{1000, "index: draft file", ""}, {2000, "", ""}})
	}
	add_thread(&recording, 4, "", {{1000, "compiler: read output", ""}, {2000, "", ""}})
	output := report_on(t, recording)
	expect_row(t, output, "  index: find sources", "100.0% 100.0% 4.000 4.000 1 4.000")
	expect_row(t, output, "  index: draft file", "50.0% 50.0% 2.000 2.000 2 1.000")
	expect_row(t, output, "unnamed thread", "25.0% 0.0% 1.000 0.000")
}

@(test)
small_zones_are_summed_up_unless_asked_for :: proc(t: ^testing.T) {
	recording := new_recording()
	add_thread(&recording, 1, "main", {
		{0, "sample", ""},
		{100, "small", ""}, {105, "", ""},
		{200, "tiny", ""}, {202, "", ""},
		{10_000, "", ""},
	})
	output := report_on(t, recording, "--frame", "1")
	expect_text_in(t, output, "2 smaller zones")
	expect_no_text_in(t, output, "tiny")
	output = report_on(t, recording, "--frame", "1", "--least", "0")
	expect_row(t, output, "  tiny", "0.0% 0.0% 0.002 0.002 1 0.002")
}

@(test)
a_rare_zone_is_small_when_it_is_small_for_a_slow_frame :: proc(t: ^testing.T) {
	recording := new_recording()
	add_thread(&recording, 1, "main", {
		{1000, "sample", ""}, {2000, "", ""},
		{3000, "sample", ""}, {4000, "", ""},
		{5000, "sample", ""}, {5000, "rare", ""}, {5050, "", ""}, {6000, "large", ""}, {9000, "", ""}, {15_000, "", ""},
	})
	output := report_on(t, recording)
	expect_row(t, output, "  large", "0.000 3.000 1.000 1.000 0.3")
	expect_text_in(t, output, "1 smaller zone")
	expect_no_text_in(t, output, "rare")
}

@(test)
a_trace_that_was_cut_off_is_read_as_far_as_it_goes :: proc(t: ^testing.T) {
	whole := two_samples()
	for size in 0 ..< len(whole.bytes) {
		trace, problem := traces.read(whole.bytes[:size], context.temp_allocator)
		if problem == "" && len(trace.threads) > 0 {
			testing.expectf(t, trace.is_cut || trace.unfinished > 0 || len(trace.threads) == 1, "nothing is missing after %d bytes", size)
		}
	}
	cut := Recording{}
	cut.bytes = make([dynamic]u8, context.temp_allocator)
	append(&cut.bytes, ..whole.bytes[:len(whole.bytes) - 9])
	output := report_on(t, cut, "--frame", "slowest")
	expect_text_in(t, output, "cut off")
	expect_row(t, output, "      sema: load package", "50.0% 50.0% 2.000 2.000 1 2.000 /odin/core/os")
}

@(test)
damaged_bytes_never_break_the_reading_of_a_trace :: proc(t: ^testing.T) {
	whole := two_samples()
	for i in 0 ..< len(whole.bytes) {
		kept := whole.bytes[i]
		for changed in ([?]u8{0, 9, 255}) {
			whole.bytes[i] = changed
			_, _ = traces.read(whole.bytes[:], context.temp_allocator)
		}
		whole.bytes[i] = kept
	}
}

@(private = "file")
expect_problem :: proc(t: ^testing.T, arguments: []string, expected: string, loc := #caller_location) {
	answer := traces.run(arguments, context.temp_allocator)
	testing.expect_value(t, answer.output, "", loc = loc)
	testing.expect_value(t, answer.problem, expected, loc = loc)
}

@(test)
what_cannot_be_reported_is_a_problem :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expect_problem(t, {}, "name a trace")
	expect_problem(t, {"a.spall", "--frme", "1"}, "unknown option --frme")
	expect_problem(t, {"a.spall", "--frame"}, "--frame needs a value")
	expect_problem(t, {"a.spall", "b.spall"}, "name one trace, and the other after --against")
	expect_problem(t, {"a.spall", "--least", "much"}, "--least needs a percentage, not much")
	expect_problem(t, {"/nowhere/a.spall"}, "cannot read /nowhere/a.spall")
	directory := testkit.create_directory({})
	defer testkit.remove_directory(directory)
	path := fmt.tprintf("%s/a.spall", directory)
	testing.expect(t, os.write_entire_file(path, "not a trace at all, but long enough") == nil)
	expect_problem(t, {path}, fmt.tprintf("%s is not a trace", path))
	recording := two_samples()
	testing.expect(t, os.write_entire_file(path, recording.bytes[:]) == nil)
	expect_problem(t, {path, "--frame", "9"}, "there is no frame 9")
	expect_problem(t, {path, "--frame", "fastest"}, "no frame is called fastest")
	expect_problem(t, {path, "--only", "hover"}, "no frame of request: run contains hover")
	expect_problem(t, {path, "--zone", "smple"}, "no zone is called smple")
	expect_problem(t, {path, "--against", "typical"}, "choose a --frame to compare with typical")
}
