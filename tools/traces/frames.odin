package traces

import "core:slice"
import "core:strconv"
import "core:strings"

@(private)
SAMPLE :: "sample"

@(private = "file")
REQUEST :: "request: run"

@(private)
Frame :: struct {
	using span:   Span,
	number:       int,
	thread, zone: int,
	label:        string,
	is_disturbed: bool,
}

@(private)
Kind :: struct {
	label:  string,
	frames: []Frame,
}

@(private)
Choice :: struct {
	zone, only: string,
}

@(private)
zone_of_frames :: proc(trace: Trace, asked: string) -> (name: string, found: bool) {
	if asked != "" {
		return asked, has_zone(trace, asked)
	}
	for candidate in ([?]string{SAMPLE, REQUEST}) {
		if has_zone(trace, candidate) {
			return candidate, true
		}
	}
	return "", true
}

@(private = "file")
has_zone :: proc(trace: Trace, name: string) -> bool {
	for thread in trace.threads {
		for zone in thread.zones {
			if zone.name == name {
				return true
			}
		}
	}
	return false
}

@(private)
find_frames :: proc(trace: Trace, name: string) -> []Frame {
	frames := make([dynamic]Frame)
	for thread, i in trace.threads {
		for zone, j in thread.zones {
			if zone.name != name {
				continue
			}
			label := zone.detail
			if label == "" && zone.parent >= 0 {
				label = thread.zones[zone.parent].name
			}
			append(&frames, Frame{span = {zone.start, zone.end}, thread = i, zone = j, label = label if label != "" else "all"})
		}
	}
	slice.stable_sort_by(frames[:], proc(a, b: Frame) -> bool {
		return a.start < b.start
	})
	for &frame, i in frames {
		frame.number = i + 1
		for flush in trace.flushes {
			frame.is_disturbed ||= flush.start < frame.end && flush.end > frame.start
		}
	}
	return frames[:]
}

@(private)
only_labelled :: proc(frames: []Frame, only: string) -> []Frame {
	if only == "" {
		return frames
	}
	exact := make([dynamic]Frame)
	similar := make([dynamic]Frame)
	for frame in frames {
		if frame.label == only {
			append(&exact, frame)
		}
		if strings.contains(frame.label, only) {
			append(&similar, frame)
		}
	}
	return exact[:] if len(exact) > 0 else similar[:]
}

@(private)
group_by_label :: proc(frames: []Frame) -> []Kind {
	labels := make([dynamic]string)
	groups := make(map[string][dynamic]Frame)
	for frame in frames {
		if frame.label not_in groups {
			append(&labels, frame.label)
			groups[frame.label] = make([dynamic]Frame)
		}
		append(&groups[frame.label], frame)
	}
	kinds := make([]Kind, len(labels))
	for label, i in labels {
		kinds[i] = {label, groups[label][:]}
	}
	return kinds
}

@(private)
from_fast_to_slow :: proc(frames: []Frame) -> []Frame {
	sorted := make([dynamic]Frame, 0, len(frames))
	for frame in frames {
		if !frame.is_disturbed {
			append(&sorted, frame)
		}
	}
	slice.stable_sort_by(sorted[:], proc(a, b: Frame) -> bool {
		return a.end - a.start < b.end - b.start
	})
	return sorted[:]
}

@(private)
percentile :: proc(sorted: []$T, percent: int) -> T {
	return sorted[min(len(sorted) - 1, len(sorted) * percent / 100)]
}

@(private)
is_name_of_frame :: proc(which: string) -> bool {
	_, is_number := strconv.parse_int(which, 10)
	return is_number || which == "typical" || which == "p99" || which == "slowest"
}

@(private)
choose_frame :: proc(frames: []Frame, which: string) -> (chosen: Frame, problem: string) {
	if number, is_number := strconv.parse_int(which, 10); is_number {
		for frame in frames {
			if frame.number == number {
				return frame, ""
			}
		}
		return {}, strings.concatenate({"there is no frame ", which})
	}
	if !is_name_of_frame(which) {
		return {}, strings.concatenate({"no frame is called ", which})
	}
	sorted := from_fast_to_slow(frames)
	if len(sorted) == 0 {
		return {}, "the trace was being written during every frame"
	}
	switch which {
	case "typical":
		return percentile(sorted, 50), ""
	case "p99":
		return percentile(sorted, 99), ""
	}
	return sorted[len(sorted) - 1], ""
}
