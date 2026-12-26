package traces

import "core:slice"
import "core:strconv"

@(private)
Node :: struct {
	name:           string,
	children:       [dynamic]^Node,
	total, own:     i64,
	calls:          int,
	longest:        i64,
	longest_detail: string,
	count_calls:    int,
	count:          int,
	frame:          int,
	per_frame:      [dynamic]i64,
	is_thread:      bool,
}

@(private)
Hierarchy :: struct {
	using root:  Node,
	frame_count: int,
	duration:    i64,
	durations:   [dynamic]i64,
}

@(private = "file")
Placed :: struct {
	zone: int,
	node: ^Node,
}

@(private)
add_frame :: proc(hierarchy: ^Hierarchy, trace: Trace, frame: Frame) {
	hierarchy.frame_count += 1
	hierarchy.duration += frame.end - frame.start
	append(&hierarchy.durations, frame.end - frame.start)
	if frame.thread >= 0 {
		add_zones_below(hierarchy, trace.threads[frame.thread], frame)
	}
	for thread, i in trace.threads {
		if i != frame.thread {
			add_zones_during(hierarchy, thread, frame.span)
		}
	}
}

@(private)
whole :: proc(trace: Trace) -> Frame {
	return {span = trace.span, thread = -1, number = 1}
}

@(private = "file")
add_zones_below :: proc(hierarchy: ^Hierarchy, thread: Thread, frame: Frame) {
	path := make([dynamic]Placed)
	defer delete(path)
	for i := frame.zone; i < len(thread.zones); i += 1 {
		if i > frame.zone && thread.zones[i].parent < frame.zone {
			break
		}
		place(hierarchy, hierarchy, &path, thread, i, frame.span)
	}
}

@(private = "file")
add_zones_during :: proc(hierarchy: ^Hierarchy, thread: Thread, span: Span) {
	first, _ := slice.binary_search_by(thread.zones[:], span.start, proc(zone: Zone, at: i64) -> slice.Ordering {
		return .Less if zone.start < at else .Greater
	})
	open := make([dynamic]int)
	defer delete(open)
	for i := first - 1; i >= 0; i = thread.zones[i].parent {
		if thread.zones[i].end > span.start {
			append(&open, i)
		}
	}
	if len(open) == 0 && (first == len(thread.zones) || thread.zones[first].start >= span.end) {
		return
	}
	name := thread.name if thread.name != "" else "unnamed thread"
	top := child_of(hierarchy, name)
	top.is_thread = true
	path := make([dynamic]Placed)
	defer delete(path)
	#reverse for i in open {
		place(hierarchy, top, &path, thread, i, span)
	}
	for i := first; i < len(thread.zones) && thread.zones[i].start < span.end; i += 1 {
		place(hierarchy, top, &path, thread, i, span)
	}
}

@(private = "file")
place :: proc(hierarchy: ^Hierarchy, top: ^Node, path: ^[dynamic]Placed, thread: Thread, index: int, span: Span) {
	zone := thread.zones[index]
	if zone.name == IDLE {
		return
	}
	for len(path) > 0 && path[len(path) - 1].zone != zone.parent {
		pop(path)
	}
	parent := path[len(path) - 1].node if len(path) > 0 else top
	node := child_of(parent, zone.name)
	append(path, Placed{index, node})
	if count, is_count := strconv.parse_int(zone.detail, 10); is_count {
		node.count_calls += 1
		node.count += count
		node.calls += 1
		return
	}
	duration := min(zone.end, span.end) - max(zone.start, span.start)
	node.calls += 1
	node.own += duration
	add_time(node, duration, hierarchy.frame_count)
	if node.calls == 1 || duration > node.longest {
		node.longest = duration
		node.longest_detail = zone.detail
	}
	if parent.is_thread {
		add_time(parent, duration, hierarchy.frame_count)
	} else if parent != &hierarchy.root {
		parent.own -= duration
	}
}

@(private = "file")
add_time :: proc(node: ^Node, duration: i64, frame: int) {
	node.total += duration
	if node.frame != frame {
		node.frame = frame
		append(&node.per_frame, 0)
	}
	node.per_frame[len(node.per_frame) - 1] += duration
}

@(private)
child_of :: proc(parent: ^Node, name: string) -> ^Node {
	child := find_child(parent, name)
	if child == nil {
		child = new(Node)
		child.name = name
		child.children.allocator = context.allocator
		child.per_frame.allocator = context.allocator
		append(&parent.children, child)
	}
	return child
}

@(private)
find_child :: proc(parent: ^Node, name: string) -> ^Node {
	if parent != nil {
		for child in parent.children {
			if child.name == name {
				return child
			}
		}
	}
	return nil
}

@(private)
sort_all_times :: proc(hierarchy: ^Hierarchy) {
	slice.sort(hierarchy.durations[:])
	sort_times(hierarchy)
}

@(private = "file")
sort_times :: proc(node: ^Node) {
	slice.sort(node.per_frame[:])
	for child in node.children {
		sort_times(child)
	}
	slice.stable_sort_by(node.children[:], proc(a, b: ^Node) -> bool {
		return a.total > b.total
	})
}

@(private)
time_at :: proc(node: ^Node, frame_count, percent: int) -> i64 {
	if node == nil || frame_count == 0 {
		return 0
	}
	rank := min(frame_count - 1, frame_count * percent / 100) - (frame_count - len(node.per_frame))
	return node.per_frame[rank] if rank >= 0 else 0
}

@(private)
is_count :: proc(node: ^Node) -> bool {
	return node.count_calls > 0 && node.count_calls == node.calls
}
