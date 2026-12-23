package bench

import "../src/threads"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

WARMUP_COUNT :: 100
ROUND_COUNT :: 5

Result :: struct {
	p50, p99, worst: time.Duration,
	is_finished:     bool,
}

Benchmark :: struct {
	name:         string,
	limit:        time.Duration,
	sample_count: int,
	run:          proc(recorder: ^Recorder),
}

Recorder :: struct {
	samples:   []time.Duration,
	taken:     int,
	skipped:   int,
	started:   time.Tick,
	is_failed: bool,
}

next_sample :: proc(recorder: ^Recorder) -> bool {
	return recorder.taken < len(recorder.samples) && !recorder.is_failed
}

begin :: proc(recorder: ^Recorder) {
	recorder.started = time.tick_now()
}

end :: proc(recorder: ^Recorder) {
	elapsed := time.tick_since(recorder.started)
	if recorder.skipped < WARMUP_COUNT {
		recorder.skipped += 1
		return
	}
	recorder.samples[recorder.taken] = elapsed
	recorder.taken += 1
}

run_benchmarks :: proc(benchmarks: []Benchmark, filter: string) -> (found, all_passed: bool) {
	all_passed = true
	for benchmark in benchmarks {
		if !strings.contains(benchmark.name, filter) {
			continue
		}
		if !found {
			fmt.printfln("%-44s %10s %10s %10s %10s", "benchmark", "p50", "p99", "worst", "p99 limit")
		}
		found = true
		all_passed &&= run_rounds(benchmark)
	}
	return
}

run_rounds :: proc(benchmark: Benchmark) -> (passed: bool) {
	rounds: [ROUND_COUNT]time.Duration
	for &p99 in rounds {
		result := measure(benchmark)
		if !result.is_finished {
			fmt.printfln("%-44s DID NOT FINISH", benchmark.name)
			return false
		}
		p99 = result.p99
		fmt.printfln(
			"%-44s %10s %10s %10s %10s",
			benchmark.name,
			milliseconds(result.p50),
			milliseconds(result.p99),
			milliseconds(result.worst),
			milliseconds(benchmark.limit),
		)
	}
	slice.sort(rounds[:])
	typical := rounds[ROUND_COUNT / 2]
	passed = typical <= benchmark.limit
	fmt.printfln("%-44s %s: the median p99 is %s", benchmark.name, "PASSED" if passed else "TOO SLOW", milliseconds(typical))
	return
}

measure :: proc(benchmark: Benchmark) -> (result: Result) {
	recorder := Recorder {
		samples = make([]time.Duration, benchmark.sample_count),
	}
	defer delete(recorder.samples)
	benchmark.run(&recorder)
	if recorder.is_failed {
		return
	}
	slice.sort(recorder.samples)
	return {
		p50 = percentile(recorder.samples, 50),
		p99 = percentile(recorder.samples, 99),
		worst = recorder.samples[len(recorder.samples) - 1],
		is_finished = true,
	}
}

percentile :: proc(sorted: []time.Duration, percent: int) -> time.Duration {
	return sorted[min(len(sorted) - 1, len(sorted) * percent / 100)]
}

milliseconds :: proc(duration: time.Duration) -> string {
	return fmt.tprintf("%.3f ms", time.duration_milliseconds(duration))
}

main :: proc() {
	filter := os.args[1] if len(os.args) > 1 else ""
	if filter == READ_EVERYTHING {
		read_everything()
		return
	}
	threads.set_urgency(.Interactive)
	found, is_fast := run_benchmarks(BENCHMARKS, filter)
	is_small := true
	if strings.contains(MEMORY_BENCHMARK, filter) {
		found = true
		is_small = run_memory_benchmark()
	}
	if !found {
		fmt.eprintfln("no benchmark is called %q", filter)
	}
	if !found || !is_fast || !is_small {
		os.exit(1)
	}
}

BENCHMARKS := []Benchmark {
	{"reparse 5,000 lines after a keystroke", 2 * time.Millisecond, 2_000, reparse_after_keystroke},
	{"edit to answer through the server", 3 * time.Millisecond, 2_000, edit_to_answer},
	{"rank and write 5,000 completions", 3 * time.Millisecond, 2_000, write_completions},
}
