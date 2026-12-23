package lsp

import "core:bytes"
import "core:io"
import "core:strconv"
import "core:strings"

MAX_BODY_LENGTH :: 256 << 20

@(private = "file")
LENGTH_HEADER :: "content-length:"

Frame_Reader :: struct {
	source:     io.Reader,
	buffer:     [64 << 10]byte,
	start, end: int,
}

init_frame_reader :: proc(reader: ^Frame_Reader, source: io.Reader) {
	reader.source = source
	reader.start = 0
	reader.end = 0
}

read_frame_header :: proc(reader: ^Frame_Reader) -> (body_length: int, ok: bool) {
	length := -1
	for {
		line := read_header_line(reader) or_return
		if line == "" {
			if length >= 0 {
				return length, true
			}
			continue
		}
		if value, found := length_header_value(line); found {
			parsed, valid := strconv.parse_int(value, 10)
			length = parsed if valid && parsed <= MAX_BODY_LENGTH else -1
		}
	}
}

read_frame_body :: proc(reader: ^Frame_Reader, body: []byte) -> (ok: bool) {
	buffered := copy(body, reader.buffer[reader.start:reader.end])
	reader.start += buffered
	_, err := io.read_full(reader.source, body[buffered:])
	return err == nil
}

write_frame_header :: proc(buffer: []byte, body_length: int) -> string {
	output := strings.builder_from_bytes(buffer)
	strings.write_string(&output, "Content-Length: ")
	strings.write_int(&output, body_length)
	strings.write_string(&output, "\r\n\r\n")
	return strings.to_string(output)
}

@(private = "file")
read_header_line :: proc(reader: ^Frame_Reader) -> (line: string, ok: bool) {
	searched := reader.start
	for {
		if newline := bytes.index_byte(reader.buffer[searched:reader.end], '\n'); newline >= 0 {
			line = string(reader.buffer[reader.start:searched + newline])
			reader.start = searched + newline + 1
			return strings.trim_right(line, "\r"), true
		}
		searched = reader.end
		make_room(reader, &searched)
		count, err := io.read(reader.source, reader.buffer[reader.end:])
		reader.end += count
		if err != nil && count == 0 {
			return "", false
		}
	}
}

@(private = "file")
make_room :: proc(reader: ^Frame_Reader, searched: ^int) {
	if reader.end < len(reader.buffer) {
		return
	}
	if reader.start == 0 {
		reader.start = reader.end - len(LENGTH_HEADER)
	}
	kept := copy(reader.buffer[:], reader.buffer[reader.start:reader.end])
	reader.start = 0
	reader.end = kept
	searched^ = kept
}

@(private = "file")
length_header_value :: proc(line: string) -> (value: string, found: bool) {
	for start := len(line) - len(LENGTH_HEADER); start >= 0; start -= 1 {
		end := start + len(LENGTH_HEADER)
		if line[end - 1] == ':' && strings.equal_fold(line[start:end], LENGTH_HEADER) {
			return strings.trim_space(line[end:]), true
		}
	}
	return "", false
}
