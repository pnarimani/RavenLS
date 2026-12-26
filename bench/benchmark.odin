package bench

import "../src/threads"
import "../src/trace"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

WARMUP_COUNT :: 30
ROUND_COUNT :: 3
ROUND_TIME :: 500 * time.Millisecond
FEWEST_SAMPLES :: 20

Result :: struct {
	p50, p99, worst: time.Duration,
	is_finished:     bool,
}

Benchmark :: struct {
	name: string,
	kind: Kind,
}

Kind :: union {
	Latency,
	Memory,
}

Latency :: struct {
	limit:        time.Duration,
	sample_count: int,
	run:          proc(recorder: ^Recorder),
}

Memory :: struct {
	limit: int,
	run:   proc(),
}

Recorder :: struct {
	samples:   []time.Duration,
	taken:     int,
	skipped:   int,
	started:   time.Tick,
	measured:  time.Duration,
	is_failed: bool,
	is_timed:  bool,
}

next_sample :: proc(recorder: ^Recorder) -> bool {
	is_long_enough := recorder.is_timed && recorder.measured >= ROUND_TIME && recorder.taken >= FEWEST_SAMPLES
	return recorder.taken < len(recorder.samples) && !is_long_enough && !recorder.is_failed
}

begin :: proc(recorder: ^Recorder) {
	trace.begin("sample" if recorder.skipped >= WARMUP_COUNT else "warm-up")
	recorder.started = time.tick_now()
}

end :: proc(recorder: ^Recorder) {
	elapsed := time.tick_since(recorder.started)
	trace.end()
	record(recorder, elapsed)
}

record :: proc(recorder: ^Recorder, elapsed: time.Duration) {
	if recorder.skipped < WARMUP_COUNT {
		recorder.skipped += 1
		return
	}
	recorder.samples[recorder.taken] = elapsed
	recorder.taken += 1
	recorder.measured += elapsed
}

run_benchmarks :: proc(benchmarks: []Benchmark, filter: string) -> (found, all_passed: bool) {
	all_passed = true
	for benchmark in benchmarks {
		if !is_chosen(benchmark.name, filter) {
			continue
		}
		found = true
		trace.zone(benchmark.name)
		passed: bool
		switch kind in benchmark.kind {
		case Latency:
			passed = run_latency_rounds(benchmark.name, kind)
		case Memory:
			passed = run_memory_rounds(benchmark.name, kind)
		}
		all_passed &&= passed
	}
	return
}

is_chosen :: proc(name, filter: string) -> bool {
	rest := filter
	for part in strings.split_iterator(&rest, "|") {
		if strings.contains(name, part) {
			return true
		}
	}
	return filter == ""
}

run_latency_rounds :: proc(name: string, latency: Latency) -> (passed: bool) {
	rounds: [ROUND_COUNT]time.Duration
	fmt.printfln("%-44s %10s %10s %10s %10s", "benchmark", "p50", "p99", "worst", "p99 limit")
	for &p99 in rounds {
		result := measure(latency)
		if !result.is_finished {
			fmt.printfln("%-44s DID NOT FINISH", name)
			return false
		}
		p99 = result.p99
		fmt.printfln(
			"%-44s %10s %10s %10s %10s",
			name,
			milliseconds(result.p50),
			milliseconds(result.p99),
			milliseconds(result.worst),
			milliseconds(latency.limit),
		)
	}
	slice.sort(rounds[:])
	typical := rounds[ROUND_COUNT / 2]
	passed = typical <= latency.limit
	fmt.printfln("%-44s %s: the median p99 is %s", name, "PASSED" if passed else "TOO SLOW", milliseconds(typical))
	return
}

measure :: proc(benchmark: Latency) -> (result: Result) {
	recorder := Recorder {
		samples  = make([]time.Duration, benchmark.sample_count),
		is_timed = true,
	}
	defer delete(recorder.samples)
	benchmark.run(&recorder)
	if recorder.is_failed {
		return
	}
	samples := recorder.samples[:recorder.taken]
	slice.sort(samples)
	return {
		p50 = percentile(samples, 50),
		p99 = percentile(samples, 99),
		worst = samples[len(samples) - 1],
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
	if os.base(os.args[0]) == PRETENDED_COMPILER {
		pretend_to_be_compiler()
		return
	}
	if len(os.args) == 3 && os.args[1] == MEASURE_MEMORY {
		measure_memory(os.args[2])
		return
	}
	filter := os.args[1] if len(os.args) > 1 else ""
	trace.start()
	threads.set_urgency(.Interactive)
	found, all_passed := run_benchmarks(ALL, filter)
	trace.finish()
	if !found {
		fmt.eprintfln("no benchmark is called %q", filter)
	}
	if !found || !all_passed {
		os.exit(1)
	}
}
