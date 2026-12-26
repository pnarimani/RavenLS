package bench

import "core:fmt"
import "core:slice"
import "core:time"

SLOW_PERCENTILE :: 95
MOST_WRONG_PERCENT :: 5

Action :: struct {
	name:    string,
	limit:   time.Duration,
	samples: [dynamic]time.Duration,
	wrong:   int,
	example: string,
}

Verdict :: enum {
	Passed,
	Too_Slow,
	Wrong,
}

Summary :: struct {
	typical, slow, worst: time.Duration,
	verdict:              Verdict,
}

record :: proc(action: ^Action, elapsed: time.Duration, is_right: bool) {
	if is_right {
		append(&action.samples, elapsed)
	} else {
		action.wrong += 1
	}
}

record_answer :: proc(action: ^Action, elapsed: time.Duration, is_right: bool, place: Place, reply: Reply) {
	if !is_right && action.example == "" {
		action.example = fmt.aprintf("%q in %q of %s: %s", place.name, place.code, place.path, reply.body[:min(len(reply.body), 200)])
	}
	record(action, elapsed, is_right)
}

summarize :: proc(action: Action) -> (summary: Summary) {
	asked := len(action.samples) + action.wrong
	if len(action.samples) == 0 || action.wrong * 100 > asked * MOST_WRONG_PERCENT {
		summary.verdict = .Wrong
	}
	if len(action.samples) == 0 {
		return
	}
	sorted := slice.clone(action.samples[:], context.temp_allocator)
	slice.sort(sorted)
	summary.typical = percentile(sorted, 50)
	summary.slow = percentile(sorted, SLOW_PERCENTILE)
	summary.worst = sorted[len(sorted) - 1]
	if summary.verdict == .Passed && summary.slow > action.limit {
		summary.verdict = .Too_Slow
	}
	return
}

@(private = "file")
percentile :: proc(sorted: []time.Duration, percent: int) -> time.Duration {
	rank := (len(sorted) * percent + 99) / 100
	return sorted[max(rank, 1) - 1]
}

HEADER :: "                                                          typical      slow     worst     limit  times"

describe :: proc(action: Action, allocator := context.allocator) -> string {
	summary := summarize(action)
	verdict: string
	switch summary.verdict {
	case .Passed:
		verdict = "ok"
	case .Too_Slow:
		verdict = "TOO SLOW"
	case .Wrong:
		verdict = fmt.tprintf("WRONG: %d of %d answers, such as %s", action.wrong, len(action.samples) + action.wrong, action.example)
	}
	return fmt.aprintf(
		"  %-54s %9s %9s %9s %9s %6d  %s",
		action.name,
		milliseconds(summary.typical),
		milliseconds(summary.slow),
		milliseconds(summary.worst),
		fmt.tprintf("%.0f ms", time.duration_milliseconds(action.limit)),
		len(action.samples),
		verdict,
		allocator = allocator,
	)
}

@(private = "file")
milliseconds :: proc(duration: time.Duration) -> string {
	return fmt.tprintf("%.1f ms", time.duration_milliseconds(duration))
}
