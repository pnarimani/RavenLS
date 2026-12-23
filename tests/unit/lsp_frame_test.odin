package unit_tests

import "../../src/lsp"
import "core:fmt"
import "core:io"
import "core:strings"
import "core:testing"

@(private = "file")
Trickle :: struct {
	rest:       string,
	chunk_size: int,
}

@(private = "file")
trickle_reader :: proc(trickle: ^Trickle) -> io.Reader {
	return {
		data = trickle,
		procedure = proc(data: rawptr, mode: io.Stream_Mode, p: []byte, offset: i64, whence: io.Seek_From) -> (n: i64, err: io.Error) {
			trickle := (^Trickle)(data)
			if mode != .Read {
				return 0, .Unsupported
			}
			if trickle.rest == "" {
				return 0, .EOF
			}
			count := copy(p, trickle.rest[:min(trickle.chunk_size, len(trickle.rest))])
			trickle.rest = trickle.rest[count:]
			return i64(count), nil
		},
	}
}

@(private = "file")
expect_frames :: proc(t: ^testing.T, input: string, expected: ..string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	for chunk_size in ([]int{1, 7, 1 << 20}) {
		trickle := Trickle{input, chunk_size}
		reader: lsp.Frame_Reader
		lsp.init_frame_reader(&reader, trickle_reader(&trickle))
		bodies := make([dynamic]string)
		for {
			length := lsp.read_frame_header(&reader) or_break
			body := make([]byte, length)
			lsp.read_frame_body(&reader, body) or_break
			append(&bodies, string(body))
		}
		testing.expect_value(t, fmt.tprint(bodies[:]), fmt.tprint(expected), loc = loc)
	}
}

@(test)
frames_are_read_whatever_the_chunk_size :: proc(t: ^testing.T) {
	expect_frames(t, "Content-Length: 2\r\n\r\n{}Content-Length: 4\r\n\r\n[{}]", "{}", "[{}]")
}

@(test)
other_headers_and_loose_spelling_are_accepted :: proc(t: ^testing.T) {
	expect_frames(t, "Content-Type: a; charset=utf-8\r\ncontent-length:2\r\n\r\n{}", "{}")
	expect_frames(t, "Content-Length: 2\n\n{}", "{}")
}

@(test)
reading_recovers_after_a_broken_header :: proc(t: ^testing.T) {
	expect_frames(t, "Content-Length: many\r\n\r\n{\"lost\":1}Content-Length: 2\r\n\r\n{}", "{}")
	expect_frames(t, "Content-Length: -5\r\n\r\nContent-Length: 2\r\n\r\n{}", "{}")
	expect_frames(t, "Content-Length: 99999999999999\r\n\r\nContent-Length: 2\r\n\r\n{}", "{}")
	expect_frames(t, strings.repeat("x", 200_000, context.temp_allocator))
}

@(test)
a_frame_cut_off_by_the_end_of_input_is_dropped :: proc(t: ^testing.T) {
	expect_frames(t, "Content-Length: 2\r\n\r\n{}Content-Length: 9\r\n\r\n{", "{}")
}
