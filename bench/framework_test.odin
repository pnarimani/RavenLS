package bench

import "../src/machine"
import "../tests/testkit"
import "base:runtime"
import "core:testing"
import "core:time"

@(test)
choosing_what_to_type_leaves_temporary_folders_unpredictable :: proc(t: ^testing.T) {
	context.random_generator = runtime.default_random_generator()
	context.allocator = context.temp_allocator
	first := folder_after_choosing_what_to_type()
	second := folder_after_choosing_what_to_type()
	testing.expect(t, first != second, first)
}

@(private = "file")
folder_after_choosing_what_to_type :: proc() -> string {
	_ = mixed_methods()
	directory := testkit.create_directory(nil)
	testkit.remove_directory(directory)
	return directory
}

@(private = "file")
times_run: int

@(test)
a_latency_benchmark_runs_once :: proc(t: ^testing.T) {
	once := []Benchmark {
		{"counted", Latency{time.Second, 10, proc(recorder: ^Recorder) {
			times_run += 1
			for next_sample(recorder) {
				record(recorder, time.Microsecond)
			}
		}}},
	}
	found, all_passed := run_benchmarks(once, "")
	testing.expect(t, found && all_passed)
	testing.expect_value(t, times_run, 1)
}

@(test)
the_first_call_is_measured :: proc(t: ^testing.T) {
	samples: [10]time.Duration
	recorder := Recorder{samples = samples[:], is_timed = true}
	record(&recorder, time.Millisecond)
	testing.expect_value(t, recorder.taken, 1)
	testing.expect_value(t, samples[0], time.Millisecond)
}

@(test)
sampling_ends_after_its_time_but_never_with_under_five_samples :: proc(t: ^testing.T) {
	testing.expect_value(t, samples_taken(2_000, time.Second), 5)
	testing.expect_value(t, samples_taken(2_000, 20 * time.Millisecond), 10)
}

@(test)
sampling_takes_at_most_200_samples :: proc(t: ^testing.T) {
	testing.expect_value(t, samples_taken(2_000, time.Nanosecond), 200)
	testing.expect_value(t, samples_taken(50, time.Nanosecond), 50)
}

@(private = "file")
samples_taken :: proc(sample_count: int, each: time.Duration) -> int {
	recorder := create_recorder(sample_count)
	defer delete(recorder.samples)
	for next_sample(&recorder) {
		record(&recorder, each)
	}
	return recorder.taken
}

@(private = "file")
builds, tear_downs: int

@(private = "file")
counted_setup := Setup {
	build = proc() {
		builds += 1
	},
	tear_down = proc() {
		tear_downs += 1
	},
}

@(test)
a_shared_setup_is_built_once_and_torn_down_after_the_run :: proc(t: ^testing.T) {
	use_it :: proc(recorder: ^Recorder) {
		use_setup(&counted_setup)
		for next_sample(recorder) {
			record(recorder, time.Microsecond)
		}
	}
	both := []Benchmark{{"first", Latency{time.Second, 5, use_it}}, {"second", Latency{time.Second, 5, use_it}}}
	_, _ = run_benchmarks(both, "")
	testing.expect_value(t, builds, 1)
	testing.expect_value(t, tear_downs, 1)
	_, _ = run_benchmarks(both, "second")
	testing.expect_value(t, builds, 2)
	testing.expect_value(t, tear_downs, 2)
}

@(test)
a_server_short_of_memory_leaves_the_others_alone :: proc(t: ^testing.T) {
	low, plenty := low_memory_machine(), simulated_machine()
	testing.expect_value(t, low.read(low.data).pressure, machine.Pressure.Low)
	testing.expect_value(t, plenty.read(plenty.data).pressure, machine.Pressure.Plenty)
}
