package bench

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

WARMUP_COUNT :: 100
MAX_ATTEMPTS :: 3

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

run_benchmarks :: proc(benchmarks: []Benchmark, filter: string) -> (all_passed: bool) {
	all_passed = true
	fmt.printfln("%-44s %10s %10s %10s %10s", "benchmark", "p50", "p99", "worst", "p99 limit")
	for benchmark in benchmarks {
		if !strings.contains(benchmark.name, filter) {
			continue
		}
		passed: bool
		for attempt := 0; attempt < MAX_ATTEMPTS && !passed; attempt += 1 {
			result := measure(benchmark)
			if !result.is_finished {
				fmt.printfln("%-44s DID NOT FINISH", benchmark.name)
				break
			}
			passed = result.p99 <= benchmark.limit
			fmt.printfln(
				"%-44s %10s %10s %10s %10s %s",
				benchmark.name,
				milliseconds(result.p50),
				milliseconds(result.p99),
				milliseconds(result.worst),
				milliseconds(benchmark.limit),
				"" if passed else "TOO SLOW",
			)
		}
		all_passed &&= passed
	}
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
	if !run_benchmarks(BENCHMARKS, filter) {
		os.exit(1)
	}
}

BENCHMARKS := []Benchmark {
	{"reparse 5,000 lines after a keystroke", 2 * time.Millisecond, 2_000, reparse_after_keystroke},
	{"edit to answer through the server", 3 * time.Millisecond, 2_000, edit_to_answer},
}
