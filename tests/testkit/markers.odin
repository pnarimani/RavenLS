package testkit

import "core:fmt"
import "core:slice"
import "core:strings"

CURSOR :: "<|>"
CLOSE :: "|>"

@(rodata)
KNOWN_LABELS := []string{"def", "ref", "sel", "error", "warning", "info", "hint", "symbol", "name", "fold", "link", "text", "read", "write", "impl"}

@(rodata)
RESOLUTION_LABELS := []string{"def", "ref", "type", "value", "kind", "expects", "nothing", "candidates"}

Marked_Range :: struct {
	label:      string,
	message:    string,
	start, end: int,
}

Marked_Source :: struct {
	text:   string,
	cursor: Maybe(int),
	ranges: []Marked_Range,
}

parse_markers :: proc(source: string, labels := KNOWN_LABELS) -> (marked: Marked_Source, problem: string) {
	code := strings.builder_make(0, len(source))
	ranges := make([dynamic]Marked_Range)
	open_ranges := make([dynamic]int)

	for i := 0; i < len(source); {
		rest := source[i:]
		if strings.has_prefix(rest, CURSOR) {
			if marked.cursor != nil {
				return {}, "there is more than one cursor <|>"
			}
			marked.cursor = strings.builder_len(code)
			i += len(CURSOR)
			continue
		}
		if strings.has_prefix(rest, CLOSE) {
			index, any_open := pop_safe(&open_ranges)
			if !any_open {
				return {}, "|> closes no marker"
			}
			ranges[index].end = strings.builder_len(code)
			i += len(CLOSE)
			continue
		}
		if label, message, length, is_marker := parse_opening_marker(rest); is_marker {
			if !slice.contains(labels, label) {
				return {}, fmt.aprintf("<%s| is not a known marker", label)
			}
			append(&open_ranges, len(ranges))
			start := strings.builder_len(code)
			append(&ranges, Marked_Range{label, message, start, start})
			i += length
			continue
		}
		strings.write_byte(&code, source[i])
		i += 1
	}

	if index, any_open := pop_safe(&open_ranges); any_open {
		return {}, fmt.aprintf("marker <%s| is never closed with |>", ranges[index].label)
	}
	marked.text = strings.to_string(code)
	marked.ranges = ranges[:]
	return marked, ""
}

@(private = "file")
parse_opening_marker :: proc(source: string) -> (label, message: string, length: int, ok: bool) {
	if len(source) < 3 || source[0] != '<' {
		return
	}
	end := 1
	for end < len(source) && (source[end] >= 'a' && source[end] <= 'z' || source[end] == '_') {
		end += 1
	}
	if end == 1 || end == len(source) {
		return
	}
	label = source[1:end]
	switch source[end] {
	case '|':
		return label, "", end + 1, true
	case ':':
		bar := strings.index_byte(source[end:], '|')
		newline := strings.index_byte(source[end:], '\n')
		if bar < 0 || newline >= 0 && newline < bar {
			return
		}
		return label, strings.trim_space(source[end + 1:end + bar]), end + bar + 1, true
	}
	return
}

render_markers :: proc(marked: Marked_Source) -> string {
	Renderer :: struct {
		code:    strings.Builder,
		text:    string,
		written: int,
		cursor:  int,
	}

	write_cursor :: proc(renderer: ^Renderer) {
		if renderer.cursor == renderer.written {
			strings.write_string(&renderer.code, CURSOR)
			renderer.cursor = -1
		}
	}

	write_until :: proc(renderer: ^Renderer, end: int) {
		if renderer.cursor >= renderer.written && renderer.cursor < end {
			strings.write_string(&renderer.code, renderer.text[renderer.written:renderer.cursor])
			renderer.written = renderer.cursor
			write_cursor(renderer)
		}
		strings.write_string(&renderer.code, renderer.text[renderer.written:end])
		renderer.written = end
	}

	close_range :: proc(renderer: ^Renderer, end: int) {
		write_until(renderer, end)
		write_cursor(renderer)
		strings.write_string(&renderer.code, CLOSE)
	}

	ranges := slice.clone(marked.ranges)
	slice.stable_sort_by(ranges, proc(a, b: Marked_Range) -> bool {
		return a.start < b.start || a.start == b.start && a.end > b.end
	})

	renderer := Renderer {
		code   = strings.builder_make(),
		text   = marked.text,
		cursor = marked.cursor.? or_else -1,
	}
	open_ends := make([dynamic]int)
	for range in ranges {
		for len(open_ends) > 0 && open_ends[len(open_ends) - 1] <= range.start {
			close_range(&renderer, pop(&open_ends))
		}
		write_until(&renderer, range.start)
		if range.message == "" {
			fmt.sbprintf(&renderer.code, "<%s|", range.label)
		} else {
			fmt.sbprintf(&renderer.code, "<%s: %s|", range.label, range.message)
		}
		append(&open_ends, range.end)
	}
	for len(open_ends) > 0 {
		close_range(&renderer, pop(&open_ends))
	}
	write_until(&renderer, len(marked.text))
	write_cursor(&renderer)
	return strings.to_string(renderer.code)
}
