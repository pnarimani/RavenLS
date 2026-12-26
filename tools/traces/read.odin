package traces

import "core:mem"
import "core:prof/spall"

FLUSH :: "Spall Trace Buffer Flush"
IDLE :: "idle"

@(private = "file")
VERSION :: 3

Zone :: struct {
	name, detail: string,
	start, end:   i64,
	parent:       int,
}

Thread :: struct {
	id:    u32,
	name:  string,
	zones: [dynamic]Zone,
}

Span :: struct {
	start, end: i64,
}

Trace :: struct {
	threads:    []Thread,
	flushes:    []Span,
	span:       Span,
	unfinished: int,
	is_cut:     bool,
}

@(private = "file")
Reading :: struct {
	threads: [dynamic]Thread,
	open:    [dynamic]int,
	last:    [dynamic]i64,
	flushed: [dynamic]Maybe(i64),
	flushes: [dynamic]Span,
	scale:   f64,
}

read :: proc(data: []u8, allocator := context.allocator) -> (trace: Trace, problem: string) {
	context.allocator = allocator
	header, has_header := take(data, 0, spall.Manual_Stream_Header)
	if !has_header || header.magic != spall.MANUAL_MAGIC || header.version != VERSION {
		return {}, "is not a trace"
	}
	reading := Reading {
		scale = f64(header.timestamp_scale),
	}
	if !(reading.scale > 0 && reading.scale < 1e9) {
		return {}, "is not a trace"
	}
	offset := size_of(spall.Manual_Stream_Header)
	for offset < len(data) {
		block, has_block := take(data, offset, spall.Manual_Buffer_Header)
		if !has_block {
			trace.is_cut = true
			break
		}
		offset += size_of(spall.Manual_Buffer_Header)
		end := offset + int(block.size)
		is_whole := end <= len(data)
		if !read_events(&reading, thread_of(&reading, u32(block.tid)), data[offset:min(end, len(data))]) || !is_whole {
			trace.is_cut = true
			break
		}
		offset = end
	}
	for &thread, i in reading.threads {
		for zone := reading.open[i]; zone >= 0; zone = thread.zones[zone].parent {
			thread.zones[zone].end = max(thread.zones[zone].start, reading.last[i])
			trace.unfinished += 1
		}
	}
	trace.threads = reading.threads[:]
	trace.flushes = reading.flushes[:]
	trace.span = span_of(trace.threads)
	return
}

@(private = "file")
take :: proc(data: []u8, offset: int, $T: typeid) -> (value: T, ok: bool) {
	if offset + size_of(T) > len(data) {
		return
	}
	mem.copy(&value, raw_data(data[offset:]), size_of(T))
	return value, true
}

@(private = "file")
thread_of :: proc(reading: ^Reading, id: u32) -> int {
	for thread, i in reading.threads {
		if thread.id == id {
			return i
		}
	}
	append(&reading.threads, Thread{id = id})
	append(&reading.open, -1)
	append(&reading.last, min(i64))
	append(&reading.flushed, nil)
	return len(reading.threads) - 1
}

@(private = "file")
read_events :: proc(reading: ^Reading, thread: int, events: []u8) -> (is_whole: bool) {
	offset := 0
	for offset < len(events) {
		#partial switch spall.Manual_Event_Type(events[offset]) {
		case .Begin:
			event := take(events, offset, spall.Begin_Event) or_return
			offset += size_of(spall.Begin_Event)
			name := take_text(events, &offset, int(event.name_len)) or_return
			detail := take_text(events, &offset, int(event.args_len)) or_return
			begin_zone(reading, thread, name, detail, time_of(reading, u64(event.ts)))
		case .End:
			event := take(events, offset, spall.End_Event) or_return
			offset += size_of(spall.End_Event)
			end_zone(reading, thread, time_of(reading, u64(event.ts)))
		case .Name_Thread, .Name_Process:
			event := take(events, offset, spall.Name_Event) or_return
			offset += size_of(spall.Name_Event)
			name := take_text(events, &offset, int(event.name_len)) or_return
			if event.type == .Name_Thread {
				reading.threads[thread].name = name
			}
		case .Pad_Skip:
			event := take(events, offset, spall.Pad_Skip) or_return
			offset += size_of(spall.Pad_Skip) + int(event.size)
		case:
			return false
		}
	}
	return offset == len(events)
}

@(private = "file")
take_text :: proc(events: []u8, offset: ^int, length: int) -> (text: string, ok: bool) {
	if offset^ + length > len(events) {
		return
	}
	text = string(events[offset^:][:length])
	offset^ += length
	return text, true
}

@(private = "file")
time_of :: proc(reading: ^Reading, ticks: u64) -> i64 {
	return i64(min(f64(ticks) * reading.scale, 1e18))
}

@(private = "file")
begin_zone :: proc(reading: ^Reading, thread: int, name, detail: string, at: i64) {
	if name == FLUSH {
		reading.flushed[thread] = at
		return
	}
	zones := &reading.threads[thread].zones
	append(zones, Zone{name = name, detail = detail, start = at, end = at, parent = reading.open[thread]})
	reading.open[thread] = len(zones) - 1
	reading.last[thread] = max(reading.last[thread], at)
}

@(private = "file")
end_zone :: proc(reading: ^Reading, thread: int, at: i64) {
	if start, is_flushing := reading.flushed[thread].?; is_flushing {
		append(&reading.flushes, Span{start, max(start, at)})
		reading.flushed[thread] = nil
		return
	}
	if reading.open[thread] < 0 {
		return
	}
	zone := &reading.threads[thread].zones[reading.open[thread]]
	zone.end = max(zone.start, at)
	reading.open[thread] = zone.parent
	reading.last[thread] = max(reading.last[thread], at)
}

@(private = "file")
span_of :: proc(threads: []Thread) -> Span {
	span := Span{max(i64), min(i64)}
	for thread in threads {
		for zone in thread.zones {
			if zone.name != IDLE {
				span.start = min(span.start, zone.start)
				span.end = max(span.end, zone.end)
			}
		}
	}
	return span if span.start <= span.end else {}
}
